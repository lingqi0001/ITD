import Darwin
import Foundation
import os
import QuartzCore

private let diagStackCapacity: Int32 = 64
private let diagStackFrames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: Int(diagStackCapacity))
private var diagStackCount: Int32 = 0
private var diagReadFd: Int32 = -1
private var diagWriteFd: Int32 = -1

private let diagSignalHandler: @convention(c) (Int32) -> Void = { _ in
    // Async-signal-safe: backtrace walks frame pointers without malloc, then wakes the watcher via pipe write(2).
    diagStackCount = backtrace(diagStackFrames, diagStackCapacity)
    var byte: UInt8 = 1
    if diagWriteFd >= 0 {
        _ = Darwin.write(diagWriteFd, &byte, 1)
    }
}

@_silgen_name("swift_demangle")
private func diagSwiftDemangle(
    _ mangledName: UnsafePointer<CChar>?,
    _ mangledNameLength: Int,
    _ outputBuffer: UnsafeMutablePointer<CChar>?,
    _ outputBufferSize: UnsafeMutablePointer<Int>?,
    _ flags: UInt32
) -> UnsafeMutablePointer<CChar>?

/// Crash-safe diagnostic log (Settings › Diagnostics › Add Widget Log).
///
/// Every line is written straight to the file with a `write` system call as it happens, so whatever was logged
/// before the system kills a frozen app (watchdog 0x8BADF00D) is already on disk. A session starts when Add
/// Widget is tapped; while it runs, a background thread pings the main thread every 0.25 s and logs when it is
/// blocked (for how long, the last step the main thread reached, and which views were being recomputed and how
/// many times per second), so a hang or layout loop shows up even though the main thread itself cannot log.
final class DiagLog: @unchecked Sendable {
    static let shared = DiagLog()

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("add-widget.log")
    }

    static var oldFileURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("add-widget.old.log")
    }

    private var lock = NSLock()
    private var handle: FileHandle?
    private var sessionStart = Date()
    private var watchUntil = Date.distantPast
    private var watcherRunning = false
    private var mainThread: pthread_t?
    private var stackCaptureInstalled = false
    private var lastMark = "—"
    private var counters: [String: Int] = [:]
    private var reported: [String: Int] = [:]
    private var linesThisSession = 0
    private static let maxLinesPerSession = 30000
    private static let maxFileBytes: UInt64 = 8_000_000

    private init() {}

    /// Perf probe: also sends every line to the system log, readable over USB (go-ios syslog) on Windows.
    private var mirrorToSyslog = false
    private let perfLogger = Logger(subsystem: "com.todo.app.perf", category: "perf")

    /// Whether a session is running (cheap check for callers that build expensive messages).
    var isActive: Bool {
        lock.lock(); defer { lock.unlock() }
        return Date() < watchUntil
    }

    // MARK: Session

    /// Captures the main thread handle (call on main thread at app launch or before starting a session).
    func registerMainThread() {
        guard Thread.isMainThread else { return }
        lock.lock(); defer { lock.unlock() }
        mainThread = pthread_self()
    }

    /// Starts a new session (Add Widget tapped) and watches the main thread for the next `seconds`.
    func begin(_ title: String, seconds: TimeInterval = 180) {
        lock.lock()
        if Thread.isMainThread { mainThread = pthread_self() }
        installStackCaptureLocked()
        openFileLocked()
        sessionStart = Date()
        watchUntil = Date().addingTimeInterval(seconds)
        counters = [:]
        reported = [:]
        linesThisSession = 0
        lastMark = title
        let header = "\n===== \(Self.stamp(Date())) · \(title) · build \(Self.build) · iOS \(ProcessInfo.processInfo.operatingSystemVersionString) =====\n"
        writeLocked(header)
        let armed = mainThread != nil && diagWriteFd >= 0
        let start = !watcherRunning
        watcherRunning = true
        lock.unlock()
        log("memory available: \(Self.availableMB()) MB · mainStackCapture=\(armed ? "armed" : "unavailable")")
        if start { startWatcher() }
    }

    /// Keeps the current session watching for at least `seconds` more.
    func extend(_ seconds: TimeInterval = 60) {
        lock.lock(); defer { lock.unlock() }
        let until = Date().addingTimeInterval(seconds)
        if until > watchUntil, watchUntil > Date() { watchUntil = until }
    }

    // MARK: Recording

    /// One timestamped line (any thread). Ignored outside a session.
    func log(_ message: @autoclosure () -> String) {
        guard isActive else { return }
        // Build the text before taking the lock: a message that itself reads the log's state (the watcher's
        // "last step" / counters) would otherwise wait on the lock it already holds — a deadlock that froze the
        // app (main thread then waited forever on the next log call).
        let text = message()
        lock.lock(); defer { lock.unlock() }
        guard Date() < watchUntil, linesThisSession < Self.maxLinesPerSession else { return }
        linesThisSession += 1
        let t = Date().timeIntervalSince(sessionStart)
        let thread = Thread.isMainThread ? "main" : "bg"
        writeLocked(String(format: "+%8.3fs [%@] ", t, thread) + text + "\n")
        if linesThisSession == Self.maxLinesPerSession { writeLocked("… line limit reached; only counters from now on\n") }
    }

    /// Counts a step (a view body, a rebuild) and remembers it as the last thing the main thread did.
    func count(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        guard Date() < watchUntil else { return }
        counters[key, default: 0] += 1
        if Thread.isMainThread { lastMark = key }
    }

    /// Remembers the step the main thread is entering (shown when it then blocks).
    func mark(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        guard Date() < watchUntil else { return }
        if Thread.isMainThread { lastMark = key }
    }

    /// Runs `body`, logging how long it took (always the first few times, or every time if `alwaysLog`, otherwise when slow).
    @discardableResult
    func measure<T>(_ name: String, _ detail: @autoclosure () -> String = "", alwaysLog: Bool = false, _ body: () -> T) -> T {
        guard isActive else { return body() }
        mark(name + " (running)")
        let start = CFAbsoluteTimeGetCurrent()
        let result = body()
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        lock.lock()
        counters[name, default: 0] += 1
        let n = counters[name] ?? 0
        if Thread.isMainThread { lastMark = name + " (done)" }
        lock.unlock()
        if alwaysLog || n <= 5 || ms >= 8 {
            let d = detail()
            log(String(format: "%@ #%d took %.1f ms", name, n, ms) + (d.isEmpty ? "" : " · " + d))
        }
        return result
    }

    // MARK: Viewer support

    func read(maxBytes: Int = 600_000) -> String {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: Self.fileURL) else { return "" }
        let tail = data.count > maxBytes ? data.suffix(maxBytes) : data
        return String(decoding: tail, as: UTF8.self)
    }

    /// Everything on disk (the rotated older file first), for the .txt export.
    func exportText() -> String {
        lock.lock(); defer { lock.unlock() }
        var parts: [String] = []
        for url in [Self.oldFileURL, Self.fileURL] {
            if let data = try? Data(contentsOf: url), !data.isEmpty { parts.append(String(decoding: data, as: UTF8.self)) }
        }
        return parts.joined(separator: "\n")
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: Self.fileURL)
        try? FileManager.default.removeItem(at: Self.oldFileURL)
    }

    // MARK: Main-thread watcher

    private func startWatcher() {
        let thread = Thread { [weak self] in self?.watchLoop() }
        thread.name = "DiagLog.watcher"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func watchLoop() {
        var lastRates = Date()
        while true {
            lock.lock()
            let active = Date() < watchUntil
            if !active {
                watcherRunning = false
                writeLocked("—— watcher stopped (session ended) ——\n")
            }
            lock.unlock()
            guard active else { return }
            let sent = Date()
            let ping = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { ping.signal() }
            if ping.wait(timeout: .now() + 0.5) == .timedOut {
                log("⚠️ MAIN THREAD BLOCKED ≥0.5 s · last step: \(currentMark()) · \(rateLine(since: sent))")
                var waited = 0.5
                var nextWait: TimeInterval = 0.5
                var capturedAt1s = false
                while ping.wait(timeout: .now() + nextWait) == .timedOut {
                    waited += nextWait
                    nextWait = 1.0
                    let shouldCapture = !capturedAt1s || Int(waited.rounded()) % 3 == 0
                    if shouldCapture {
                        capturedAt1s = true
                        let stack = captureMainThreadStack()
                        log(String(format: "⚠️ main blocked %.1f s · last step: %@ · %@ · mem %d MB\n%@",
                                   waited, currentMark(), rateLine(since: Date().addingTimeInterval(-1)), Self.availableMB(), stack))
                    } else {
                        log(String(format: "⚠️ main still blocked %.1f s · last step: %@ · %@ · mem %d MB",
                                   waited, currentMark(), rateLine(since: Date().addingTimeInterval(-1)), Self.availableMB()))
                    }
                }
                log(String(format: "main resumed after %.2f s · last step: %@", Date().timeIntervalSince(sent), currentMark()))
                lastRates = Date()
            } else if Date().timeIntervalSince(lastRates) >= 1 {
                let line = rateLine(since: lastRates)
                if line != "no view work" { log("per second: " + line) }
                lastRates = Date()
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    func currentMark() -> String {
        lock.lock(); defer { lock.unlock() }
        return lastMark
    }

    // MARK: Main-thread call stack capture

    private func installStackCaptureLocked() {
        guard !stackCaptureInstalled else { return }
        stackCaptureInstalled = true
        var fds = [Int32](repeating: -1, count: 2)
        guard Darwin.pipe(&fds) == 0 else { return }
        diagReadFd = fds[0]
        diagWriteFd = fds[1]
        var action = sigaction()
        action.__sigaction_u.__sa_handler = diagSignalHandler
        sigemptyset(&action.sa_mask)
        action.sa_flags = SA_RESTART
        sigaction(SIGUSR2, &action, nil)
    }

    private func captureMainThreadStack() -> String {
        lock.lock()
        let target = mainThread
        let readFd = diagReadFd
        let writeFd = diagWriteFd
        lock.unlock()

        guard let target, readFd >= 0, writeFd >= 0 else {
            return "main thread call stack unavailable (not armed)"
        }

        // Drain any stale wakeup bytes without blocking before signaling.
        var drain: UInt8 = 0
        var drainPfd = pollfd(fd: readFd, events: Int16(POLLIN), revents: 0)
        while Darwin.poll(&drainPfd, 1, 0) > 0, (drainPfd.revents & Int16(POLLIN)) != 0 {
            if Darwin.read(readFd, &drain, 1) <= 0 { break }
            drainPfd.revents = 0
        }

        diagStackCount = 0
        guard pthread_kill(target, SIGUSR2) == 0 else {
            return "main thread call stack unavailable (pthread_kill failed)"
        }

        var pfd = pollfd(fd: readFd, events: Int16(POLLIN), revents: 0)
        let ready = Darwin.poll(&pfd, 1, 150)
        guard ready > 0, (pfd.revents & Int16(POLLIN)) != 0 else {
            return "main thread call stack unavailable (signal timed out)"
        }
        _ = Darwin.read(readFd, &drain, 1)

        let count = Int(min(max(diagStackCount, 0), diagStackCapacity))
        guard count > 0 else { return "main thread call stack empty" }

        var rawFrames: [UnsafeMutableRawPointer?] = []
        rawFrames.reserveCapacity(count)
        for i in 0..<count { rawFrames.append(diagStackFrames[i]) }

        // Skip the signal handler + _sigtramp wrapper frames when present so the top line is the interrupted code.
        var startIndex = 0
        for (i, addr) in rawFrames.enumerated() {
            guard let addr else { continue }
            var info = Dl_info()
            if dladdr(addr, &info) != 0, let sname = info.dli_sname {
                let sym = String(cString: sname)
                if sym == "_sigtramp" || sym.contains("sigtramp") {
                    startIndex = min(i + 1, count - 1)
                    break
                }
            }
        }

        var lines = ["main thread call stack (\(count - startIndex) frames):"]
        for (idx, addr) in rawFrames[startIndex..<count].enumerated() {
            lines.append(Self.formatFrame(index: idx, addr: addr))
        }
        return lines.joined(separator: "\n")
    }

    private static func formatFrame(index: Int, addr: UnsafeMutableRawPointer?) -> String {
        guard let addr else { return "  #\(index) <null>" }
        let pc = UInt(bitPattern: addr)
        var info = Dl_info()
        guard dladdr(addr, &info) != 0 else {
            return "  #\(index) 0x\(String(pc, radix: 16))"
        }
        let image = info.dli_fname.map { URL(fileURLWithPath: String(cString: $0)).lastPathComponent } ?? "?"
        let baseAddr = UInt(bitPattern: info.dli_fbase)
        let imgOffset = pc >= baseAddr ? pc - baseAddr : 0
        let offsetHex = String(imgOffset, radix: 16)
        if let sname = info.dli_sname {
            let name = demangle(sname)
            let symAddr = UInt(bitPattern: info.dli_saddr)
            let symOffset = pc >= symAddr ? pc - symAddr : 0
            return "  #\(index) \(image) \(name) + \(symOffset) (0x\(offsetHex))"
        }
        return "  #\(index) \(image) 0x\(offsetHex)"
    }

    private static func demangle(_ cname: UnsafePointer<CChar>) -> String {
        let raw = String(cString: cname)
        guard raw.hasPrefix("$s") || raw.hasPrefix("$S") || raw.hasPrefix("_T") else { return raw }
        guard let demangled = diagSwiftDemangle(cname, Int(strlen(cname)), nil, nil, 0) else { return raw }
        defer { free(demangled) }
        return String(cString: demangled)
    }

    /// Counter increases since the last report, busiest first.
    private func rateLine(since: Date) -> String {
        lock.lock()
        var diffs: [(String, Int)] = []
        for (key, value) in counters {
            let d = value - (reported[key] ?? 0)
            if d > 0 { diffs.append((key, d)) }
        }
        reported = counters
        lock.unlock()
        guard !diffs.isEmpty else { return "no view work" }
        return diffs.sorted { $0.1 > $1.1 }.prefix(14).map { "\($0.0)×\($0.1)" }.joined(separator: ", ")
    }

    // MARK: File

    private func openFileLocked() {
        guard handle == nil else { return }
        let url = Self.fileURL
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value,
           size > Self.maxFileBytes {
            let old = Self.oldFileURL
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: url, to: old)
        }
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }

    private func writeLocked(_ text: String) {
        if mirrorToSyslog { perfLogger.notice("[Perf] \(text, privacy: .public)") }
        if handle == nil { openFileLocked() }
        // A plain write(2): on disk (in the kernel) as soon as it returns, even if the app is killed next.
        try? handle?.write(contentsOf: Data(text.utf8))
    }

    private static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }

    private static var build: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    /// TEMPORARY perf probe (iPad scroll lag investigation): watches the main thread and frame pacing for
    /// `seconds` after launch and mirrors everything to the system log. Remove once the lag is found.
    @MainActor
    func startPerfProbe(seconds: TimeInterval = 900) {
        lock.lock(); mirrorToSyslog = true; lock.unlock()
        begin("Perf probe", seconds: seconds)
        FramePacingProbe.shared.start(until: Date().addingTimeInterval(seconds))
    }

    static func availableMB() -> Int {
        Int(os_proc_available_memory() / 1_048_576)
    }
}




/// Frame pacing for a performance recording (Settings › Diagnostics). Once a second: frames, late frames,
/// worst frame, how long the main thread was busy, app and main-thread CPU, memory and thermal state. Every
/// late frame gets its own line with the main-thread busy time inside it and the last view step, and for
/// a second after a marked event (tab switch, glass-bar release) every frame is logged so the switch can
/// be read frame by frame.
@MainActor
final class FramePacingProbe: NSObject {
    static let shared = FramePacingProbe()
    private var link: CADisplayLink?
    private var observer: CFRunLoopObserver?
    private var until = Date.distantPast
    private var last: CFTimeInterval = 0
    private var windowStart: CFTimeInterval = 0
    private var frames = 0
    private var late = 0
    private var droppedFrames = 0
    private var worst: CFTimeInterval = 0
    /// Main-thread busy time (run loop awake), for the current frame and the current second.
    private var awakeSince: CFTimeInterval?
    private var busyFrame: CFTimeInterval = 0
    private var busySecond: CFTimeInterval = 0
    private var burstUntil: CFTimeInterval = 0
    private var burstLabel = ""
    private var burstFrame = 0
    var extraStatus: (@MainActor () -> String)?

    func start(until: Date) {
        self.until = until
        installObserver()
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    /// Logs `label` and then every frame for `seconds`, so the frames right after an action can be read one by one.
    func burst(_ label: String, seconds: CFTimeInterval = 1.0) {
        guard link != nil else { return }
        DiagLog.shared.log("▶︎ \(label) · last step: \(DiagLog.shared.currentMark())")
        burstLabel = label
        burstFrame = 0
        burstUntil = CACurrentMediaTime() + seconds
    }

    private func installObserver() {
        guard observer == nil else { return }
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let obs = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { [weak self] _, activity in
            MainActor.assumeIsolated { self?.runLoop(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), obs, .commonModes)
        observer = obs
    }

    private func runLoop(_ activity: CFRunLoopActivity) {
        let now = CACurrentMediaTime()
        if activity == .afterWaiting {
            awakeSince = now
        } else if let since = awakeSince {
            busyFrame += now - since
            busySecond += now - since
            awakeSince = nil
        }
    }

    /// Busy time so far, counting the current awake stretch up to now.
    private func takeBusyFrame(now: CFTimeInterval) -> CFTimeInterval {
        if let since = awakeSince {
            busyFrame += now - since
            busySecond += now - since
            awakeSince = now
        }
        defer { busyFrame = 0 }
        return busyFrame
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        let expected = max(l.targetTimestamp - l.timestamp, 1.0 / 120.0)
        let busy = takeBusyFrame(now: CACurrentMediaTime())
        if last > 0 {
            let dt = now - last
            frames += 1
            let isLate = dt > expected * 1.5
            if isLate {
                late += 1
                droppedFrames += max(Int((dt / expected).rounded()) - 1, 1)
            }
            worst = max(worst, dt)
            if now < burstUntil {
                burstFrame += 1
                DiagLog.shared.log(String(format: "  frame %d after %@: %.1f ms · main busy %.1f ms%@",
                                          burstFrame, burstLabel, dt * 1000, busy * 1000,
                                          isLate ? " · LATE · last step: \(DiagLog.shared.currentMark())" : ""))
            } else if isLate {
                DiagLog.shared.log(String(format: "  late frame %.1f ms (~%d dropped) · main busy %.1f ms · last step: %@",
                                          dt * 1000, max(Int((dt / expected).rounded()) - 1, 1), busy * 1000,
                                          DiagLog.shared.currentMark()))
            }
        } else {
            windowStart = now
        }
        last = now
        if now - windowStart >= 1 {
            let span = now - windowStart
            let cpu = ProcessStats.cpu()
            let status = extraStatus?() ?? ""
            DiagLog.shared.log(String(format: "frames %d · late %d · dropped ~%d · worst %.0f ms · target %.0f Hz · main busy %.0f%% · cpu app %.0f%% main %.0f%% · mem %d MB · thermal %@ %@",
                                      frames, late, droppedFrames, worst * 1000, 1 / expected,
                                      min(busySecond / span, 1) * 100, cpu.app, cpu.main,
                                      ProcessStats.footprintMB(), ProcessStats.thermal(), status))
            frames = 0; late = 0; droppedFrames = 0; worst = 0; busySecond = 0; windowStart = now
        }
        if Date() > until {
            l.invalidate(); link = nil; last = 0
            if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
            observer = nil; awakeSince = nil
        }
    }
}

/// CPU, memory and thermal readings for the performance recording.
enum ProcessStats {
    /// CPU use of the whole app and of the main thread (the task's first thread), in percent of one core.
    static func cpu() -> (app: Double, main: Double) {
        var threads: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads else { return (-1, -1) }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)),
                          vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        var app = 0.0
        var main = 0.0
        for i in 0..<Int(count) {
            var info = thread_basic_info()
            var size = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    thread_info(threads[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &size)
                }
            }
            if result == KERN_SUCCESS, info.flags & TH_FLAGS_IDLE == 0 {
                let percent = Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100
                app += percent
                if i == 0 { main = percent }
            }
            mach_port_deallocate(mach_task_self_, threads[i])
        }
        return (app, main)
    }

    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "SERIOUS"
        case .critical: return "CRITICAL"
        @unknown default: return "?"
        }
    }

    static func sysctlString(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return "?" }
        return String(cString: buffer)
    }
}
