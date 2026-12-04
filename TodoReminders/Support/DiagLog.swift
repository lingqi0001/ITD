import Foundation
import os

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

    private let lock = NSLock()
    private var handle: FileHandle?
    private var sessionStart = Date()
    private var watchUntil = Date.distantPast
    private var watcherRunning = false
    private var lastMark = "—"
    private var counters: [String: Int] = [:]
    private var reported: [String: Int] = [:]
    private var linesThisSession = 0
    private static let maxLinesPerSession = 6000
    private static let maxFileBytes: UInt64 = 3_000_000

    private init() {}

    /// Whether a session is running (cheap check for callers that build expensive messages).
    var isActive: Bool {
        lock.lock(); defer { lock.unlock() }
        return Date() < watchUntil
    }

    // MARK: Session

    /// Starts a new session (Add Widget tapped) and watches the main thread for the next `seconds`.
    func begin(_ title: String, seconds: TimeInterval = 180) {
        lock.lock()
        openFileLocked()
        sessionStart = Date()
        watchUntil = Date().addingTimeInterval(seconds)
        counters = [:]
        reported = [:]
        linesThisSession = 0
        lastMark = title
        let header = "\n===== \(Self.stamp(Date())) · \(title) · build \(Self.build) · iOS \(ProcessInfo.processInfo.operatingSystemVersionString) =====\n"
        writeLocked(header)
        let start = !watcherRunning
        watcherRunning = true
        lock.unlock()
        log("memory available: \(Self.availableMB()) MB")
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

    /// Runs `body`, logging how long it took (always the first few times, afterwards only when slow).
    @discardableResult
    func measure<T>(_ name: String, _ detail: @autoclosure () -> String = "", _ body: () -> T) -> T {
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
        if n <= 5 || ms >= 8 {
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

    func clear() {
        lock.lock(); defer { lock.unlock() }
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: Self.fileURL)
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
                while ping.wait(timeout: .now() + 1) == .timedOut {
                    waited += 1
                    log(String(format: "⚠️ main still blocked %.1f s · last step: %@ · %@ · mem %d MB",
                               waited, currentMark(), rateLine(since: Date().addingTimeInterval(-1)), Self.availableMB()))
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

    private func currentMark() -> String {
        lock.lock(); defer { lock.unlock() }
        return lastMark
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
            let old = url.deletingLastPathComponent().appendingPathComponent("add-widget.old.log")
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

    static func availableMB() -> Int {
        Int(os_proc_available_memory() / 1_048_576)
    }
}
