import SwiftUI

// Interval mode: sequence list, detail (preview + Start) and the run page that reuses the chosen timer face.
// Ported from Android IntervalScreens.kt (list / timeline bar / detail) and IntervalRunScreen.kt (run page).

struct IntervalEditorRequest: Identifiable {
    let id = UUID()
    var sequence: IntervalSequence
    var isNew: Bool
}

/// The interval tab content: the run page while a sequence plays, otherwise the list.
@MainActor
struct IntervalModePage: View {
    @EnvironmentObject private var store: TimerStore
    let palette: TimerPalette
    let pageColor: Color
    let dark: Bool
    let onEdit: (IntervalSequence) -> Void

    var body: some View {
        if store.interval.active {
            IntervalRunPage(palette: palette, pageColor: pageColor, dark: dark)
                .transition(.opacity)
        } else {
            IntervalSequenceList(onEdit: onEdit)
                .transition(.opacity)
        }
    }
}

// MARK: - List

@MainActor
private struct IntervalSequenceList: View {
    @EnvironmentObject private var store: TimerStore
    @Environment(\.zoomNamespace) private var zoom
    @StateObject private var sequenceReorder = ListRowReorder(liveIndentOverlay: true)
    @State private var activeSwipeId: String?
    let onEdit: (IntervalSequence) -> Void
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            IntervalPixelList(onEdit: onEdit)
        } else if store.sequences.isEmpty {
            ContentUnavailableView {
                Label("No activities yet", systemImage: "arrow.triangle.2.circlepath")
            } description: {
                Text("Tap + to build a routine of warm-up, work, rest and cool-down.")
            }
        } else {
            let seqs = sequenceReorder.landing.flatMap { $0.reordering(store.sequences, by: \.id) } ?? store.sequences
            let actions = ListRowDragActions(
                accepts: { _ in true },
                commit: { drop in store.reorderSequences(drop) }
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Activities")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.primary)
                        .padding(.leading, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(seqs.enumerated()), id: \.element.id) { index, seq in
                            ScrollSwipeRow(
                                rowId: seq.id,
                                activeId: $activeSwipeId,
                                dragDisabled: sequenceReorder.source != nil,
                                leading: ScrollSwipeAction(
                                    title: seq.pinned ? "Unpin" : "Pin",
                                    systemImage: seq.pinned ? "pin.slash.fill" : "pin.fill",
                                    tint: .orange
                                ) {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                        store.togglePinSequence(seq.id)
                                    }
                                },
                                trailing: [
                                    ScrollSwipeAction(title: "Edit", systemImage: "info.circle", tint: .gray) {
                                        onEdit(seq)
                                    },
                                    ScrollSwipeAction(title: "Delete", systemImage: "trash", tint: .red, isDestructive: true) {
                                        store.deleteSequence(seq)
                                    },
                                ]
                            ) {
                                NavigationLink(value: seq.id) {
                                    HStack(spacing: 12) {
                                        IntervalRow(seq: seq)
                                        Image(systemName: "chevron.right")
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .zoomSourceIfAvailable(id: seq.id, in: zoom, cornerRadius: 12)
                            .listRowDrag(sequenceReorder, id: seq.id, actions: seqs.count > 1 ? actions : nil)
                            .opacity(sequenceReorder.source == seq.id ? 0 : 1)
                            .appContextMenu {
                                Button { store.startInterval(seq) } label: { Label("Start", systemImage: "play.fill") }
                                    .disabled(seq.timeline().isEmpty)
                                Button { onEdit(seq) } label: { Label("Edit", systemImage: "pencil") }
                                Button { HomeWidgetBridge.requestAdd(HomeWidgetKind.interval.id(seq.id)) } label: {
                                    Label(HomeWidgetStrings.addToHome, systemImage: HomeWidgetStrings.addToHomeSymbol)
                                }
                                ContextMenuDeleteButton { store.deleteSequence(seq) }
                            }
                            if index < seqs.count - 1 {
                                Color(uiColor: .separator)
                                    .opacity(0.55)
                                    .frame(height: 0.5)
                                    .padding(.leading, 60)
                            }
                        }
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .pixelAwareClip(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            // No page fill here: TimerPageBackground (the skin's page colour and bloom) shows through, as on the other modes.
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: sequenceReorder.landing)
            .animation(.default, value: store.sequences)
            .simultaneousGesture(TapGesture().onEnded {
                if activeSwipeId != nil { activeSwipeId = nil }
            })
        }
    }
}

/// Badge, title, summary and total (Android IntervalRowContent).
struct IntervalRow: View {
    let seq: IntervalSequence

    var body: some View {
        let cover = CountdownCoverStore.image(for: seq.imagePath, maxPixel: 500)
        return HStack(spacing: 10) {
            IntervalBadge(color: seq.badgeColor, icon: seq.icon, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                // The pin sits right after the title text, not at the row's trailing edge.
                HStack(spacing: 4) {
                    Text(seq.title.isEmpty ? String(localized: "Untitled") : seq.title)
                        .font(.body)
                        .lineLimit(1)
                    if seq.pinned {
                        Image(systemName: "pin.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(cover == nil ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.white))
                            .rotationEffect(.degrees(45))
                            .accessibilityLabel(Text("Pinned"))
                    }
                }
                Text(seq.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !seq.description.isEmpty {
                    Text(seq.description)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary.opacity(0.8))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: -2) {
                Text(TimerFormat.clock(seq.totalSeconds))
                    .font(.title2.weight(.heavy))
                    .monospacedDigit()
                    .lineLimit(1)
                Text("total")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(cover == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
        .background {
            if let cover {
                GeometryReader { geo in
                    Image(uiImage: cover).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                    Color.black.opacity(0.4).frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .padding(.vertical, 10)
    }
}

struct IntervalBadge: View {
    let color: Color
    let icon: String
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(color))
    }
}

// MARK: - Timeline bar

/// Proportional strip of the whole run, one coloured block per phase. With `playedMs` it doubles as a progress bar.
struct IntervalTimelineBar: View {
    let segments: [IntervalSegment]
    var height: CGFloat = 12
    var playedMs: Int64? = nil
    var colorOf: (IntervalKind) -> Color = { $0.color }

    var body: some View {
        let segs = segments
        let played = playedMs
        let colorFor = colorOf
        Canvas { gc, size in
            guard !segs.isEmpty else { return }
            let totalSec = max(segs.totalSeconds, 1)
            let gap: CGFloat = (2...40).contains(segs.count) ? 2 : 0
            let usable = max(size.width - gap * CGFloat(segs.count - 1), 1)
            let radius = size.height / 2
            var x: CGFloat = 0
            var startMs: Int64 = 0
            for seg in segs {
                let w = max(usable * CGFloat(seg.seconds) / CGFloat(totalSec), 1)
                let segMs = max(Int64(seg.seconds) * 1000, 1)
                let base = colorFor(seg.kind)
                let rect = CGRect(x: x, y: 0, width: w, height: size.height)
                let shape = Path(roundedRect: rect, cornerSize: CGSize(width: min(radius, w / 2), height: radius))
                gc.fill(shape, with: .color(base.opacity(played == nil ? 1 : 0.28)))
                if let played {
                    let frac = min(max(Double(played - startMs) / Double(segMs), 0), 1)
                    if frac > 0 {
                        var g = gc
                        g.clip(to: Path(CGRect(x: x, y: 0, width: w * CGFloat(frac), height: size.height)))
                        g.fill(shape, with: .color(base))
                    }
                }
                x += w + gap
                startMs += segMs
            }
        }
        .frame(height: height)
    }
}

// MARK: - Detail

/// Preview of one activity with Start, the total, the timeline and each stage's formula (Android IntervalDetailScreen).
@MainActor
struct IntervalDetailView: View {
    @EnvironmentObject private var store: TimerStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appChrome) private var chrome
    @State private var cardSize: CGSize = .zero
    let sequenceId: String
    let onEdit: (IntervalSequence) -> Void
    /// Tab whose stack pushed this page (the Reminders home opens it from an activity widget). Starting a run
    /// from another tab switches to the Timer tab, where the run page lives.
    var originTab: AppTab = .timer

    var body: some View {
        Group {
            if let seq = store.sequences.first(where: { $0.id == sequenceId }) {
                content(seq)
            } else {
                ContentUnavailableView("Activity Deleted", systemImage: "trash")
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .restoreTabBarOnInteractivePop(originTab, clearing: "interval-preview")
    }

    /// Android IntervalDetailScreen: the same lifted portrait card as a countdown, with the cover photo
    /// (or the colour gradient and big icon), a Start pill, the total and the timeline bar.
    /// Android: with a cover photo the bar takes its colours from the photo instead of the fixed blue/green set.
    private func timelineColors(cover: UIImage?, textColor: Color) -> (IntervalKind) -> Color {
        guard let dom = cover?.dominantCoverColor else { return { $0.color } }
        return { kind in
            switch kind {
            case .focus: dom
            case .warmup: CountdownPalette.mix(dom, textColor, 0.45)
            case .rest: textColor.opacity(0.55)
            case .cooldown: textColor.opacity(0.35)
            }
        }
    }

    private func content(_ seq: IntervalSequence) -> some View {
        let timeline = seq.timeline()
        let total = timeline.totalSeconds
        let isRunning = store.interval.active && store.interval.sequence?.id == seq.id
        let argb = seq.color ?? 0xFF007AFF
        let cover = CountdownCoverStore.image(for: seq.imagePath, maxPixel: 1400)
        let gradient = CountdownPalette.gradient(for: argb)
        let lightCard = cover == nil && CountdownPalette.isLight(argb)
        let textColor = lightCard ? Color(argb: 0xFF0B0F14) : Color.white
        let pillColor: Color = {
            if let cover { return cover.averageLuminance > 0.5 ? .black : .white }
            return textColor == .white ? .white : .black
        }()
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        let card = ZStack(alignment: .bottom) {
                if let cover {
                    CountdownPhotoCardBackground(image: cover, tint: gradient[2])
                } else {
                    LinearGradient(stops: [
                        .init(color: gradient[0], location: 0),
                        .init(color: gradient[1], location: 0.55),
                        .init(color: gradient[2], location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                    Image(systemName: seq.icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 150, height: 150)
                        .foregroundStyle(Color.white)
                        .shadow(color: .black.opacity(0.28), radius: 14, y: 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.bottom, 200)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 0) {
                    Text(seq.title.isEmpty ? String(localized: "Untitled") : seq.title)
                        .font(.system(size: 22, weight: .bold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    Button {
                        store.startInterval(seq)
                        TimerHaptics.tap()
                        dismiss()
                        if originTab != .timer {
                            store.mode = .interval
                            chrome?.select(.timer)
                        }
                    } label: {
                        Label(isRunning ? LocalizedStringKey("Restart") : LocalizedStringKey("Start"), systemImage: "play.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(pillColor == .white ? Color.black : Color.white)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(Capsule().pixelFill(pillColor.opacity(timeline.isEmpty ? 0.45 : 1)))
                    }
                    .buttonStyle(TimerPressStyle())
                    .disabled(timeline.isEmpty)
                    .padding(.top, 16)
                    Text(TimerFormat.clock(total))
                        .font(.system(size: total >= 3600 ? 60 : 84, weight: .heavy))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.top, 16)
                    if !seq.description.isEmpty {
                        Text(seq.description)
                            .font(.system(size: 15))
                            .foregroundStyle(textColor.opacity(0.55))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.top, 10)
                    }
                    IntervalTimelineBar(segments: timeline, height: 10, colorOf: timelineColors(cover: cover, textColor: textColor))
                        .padding(.horizontal, 6)
                        .padding(.top, 14)
                }
                .foregroundStyle(textColor)
                .padding(.horizontal, 24)
                .padding(.bottom, 30)
            }
            .clipShape(shape)
        return card
            .measurePreviewCard($cardSize)
            .shadow(color: gradient[0].opacity(0.7), radius: 30)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 26)
            .liftedCardEntrance()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                CountdownDetailBackdrop(argb: argb, cover: cover)
                    .ignoresSafeArea()
            }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            AppToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    HomeWidgetBridge.requestAdd(HomeWidgetKind.interval.id(seq.id))
                } label: {
                    Label(HomeWidgetStrings.addToHome, systemImage: HomeWidgetStrings.addToHomeSymbol)
                }
                .tint(.primary)
            }
            .pixelHidesGlass()
            AppToolbarItemGroup(placement: .topBarTrailing) {
                PreviewCardShareButton(size: cardSize) { card } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .tint(.primary)
            }
            .pixelHidesGlass()
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            #endif
            AppToolbarItemGroup(placement: .topBarTrailing) {
                Button("Edit") { onEdit(seq) }.tint(.primary)
            }
            .pixelHidesGlass()
        }
    }
}

private extension UIImage {
    /// Average brightness of a tiny thumbnail (Android coverBundle.imageLuminance).
    var averageLuminance: Double {
        let size = CGSize(width: 8, height: 8)
        let renderer = UIGraphicsImageRenderer(size: size)
        let small = renderer.image { _ in draw(in: CGRect(origin: .zero, size: size)) }
        guard let cg = small.cgImage, let data = cg.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else { return 0.5 }
        let bpp = cg.bitsPerPixel / 8
        guard bpp >= 3 else { return 0.5 }
        var sum = 0.0
        let count = cg.width * cg.height
        for i in 0..<count {
            let o = i * bpp
            sum += 0.2126 * Double(ptr[o]) + 0.7152 * Double(ptr[o + 1]) + 0.0722 * Double(ptr[o + 2])
        }
        return sum / Double(count) / 255
    }
}
// MARK: - Run page

/// Phase colours taken from the timer skin (Android IntervalTints / intervalTintsOf): work is the skin's accent,
/// rest its face colour (or a quiet neutral), warm-up / cool-down are softer versions of those two.
struct IntervalTints {
    let work: Color
    let rest: Color
    let warmup: Color
    let cooldown: Color

    init(palette: TimerPalette, dark: Bool, pageColor: Color, content: Color) {
        let work = FaceColors(palette: palette, dark: dark, pageColor: pageColor).pageAccent
        let neutral = Color.lerp(content, pageColor, 0.5)
        func dist(_ a: Color, _ b: Color) -> Double {
            let x = a.rgba, y = b.rgba
            let r = x.r - y.r, g = x.g - y.g, bl = x.b - y.b
            return (r * r + g * g + bl * bl).squareRoot()
        }
        var rest = neutral
        if palette.solid, let disc = palette.disc,
           abs(disc.luminance - pageColor.luminance) >= 0.22, dist(disc, work) >= 0.35 {
            rest = disc
        }
        self.work = work
        self.rest = rest
        self.warmup = Color.lerp(work, pageColor, 0.45)
        self.cooldown = Color.lerp(rest, pageColor, 0.45)
    }

    func of(_ kind: IntervalKind) -> Color {
        switch kind {
        case .focus: work
        case .rest: rest
        case .warmup: warmup
        case .cooldown: cooldown
        }
    }

    /// Colour for text naming `kind`: warm-up / cool-down borrow their parent so they stay legible.
    func ink(_ kind: IntervalKind) -> Color {
        switch kind {
        case .focus, .warmup: work
        case .rest, .cooldown: rest
        }
    }
}

/// The live view of a playing sequence, drawn with the user's chosen timer face (Android IntervalRunContent).
@MainActor
private struct IntervalRunPage: View {
    @EnvironmentObject private var store: TimerStore
    let palette: TimerPalette
    let pageColor: Color
    let dark: Bool
    /// The faces only read the model while setting a time, which never happens here.
    @State private var faceModel = TimerDialModel(initialSeconds: 60)
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        let run = store.interval
        let tints = isPixel
            ? IntervalTints(pixel: PixelColors.resolve(palette: palette, dark: dark), palette: palette, dark: dark, pageColor: pageColor)
            : IntervalTints(palette: palette, dark: dark, pageColor: pageColor, content: dark ? .white : .black)
        let seg = run.current
        let kind = seg?.kind ?? .focus
        let finished = run.status == .finished
        VStack(spacing: 10) {
            if let seq = run.sequence, isPixel {
                IntervalPixelRunHeader(seq: seq)
            } else if let seq = run.sequence {
                Text(seq.title.isEmpty ? String(localized: "Untitled") : seq.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .background {
                        if let cover = CountdownCoverStore.image(for: seq.imagePath, maxPixel: 900) {
                            Color.clear
                                .overlay { Image(uiImage: cover).resizable().scaledToFill() }
                                .overlay { Color.black.opacity(0.28) }
                                .pixelAwareClip(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: 20, style: .continuous).pixelFill(seq.badgeColor.gradient)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 6)
            }
            if isPixel {
                IntervalPixelPhaseTitle(text: finished ? String(localized: "Complete") : kind.title,
                                        color: finished ? PixelColors.resolve(palette: palette, dark: dark).ink : tints.ink(kind))
            } else {
                Text(finished ? String(localized: "Complete") : kind.title)
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(finished ? Color.primary : tints.ink(kind))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.3), value: finished ? "done" : kind.rawValue)
            }
            TimerLive(clock: store.frames) { liveDial(palette: palette) }
            TimerLive(clock: store.frames) { liveTimeline(tints: tints) }
            .frame(maxWidth: 640)
            .padding(.horizontal, 24)
            // Android IntervalRunContent: Stop and Previous, the 148 pt primary, then Skip.
            TimerButtons(accent: finished ? palette.accent : tints.of(kind),
                         icon: primaryIcon(run.status), label: primaryTitle(run.status),
                         primaryWidth: 148, roundButtons: 3,
                         onPrimary: { store.intervalPrimary(); TimerHaptics.tap() },
                         leading: {
                             TimerIconButton(icon: "stop.fill", label: "Stop") { store.intervalStop(); TimerHaptics.tap() }
                             TimerIconButton(icon: "backward.end.fill", label: "Previous", enabled: !finished) { store.intervalPrevious() }
                         },
                         trailing: {
                             TimerIconButton(icon: "forward.end.fill", label: "Skip", enabled: !finished) {
                                 store.intervalSkip()
                                 TimerHaptics.tap()
                             }
                         })
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
    }

    /// Live face: re-evaluated each timer frame without redrawing the rest of the page.
    @ViewBuilder private func liveDial(palette: TimerPalette) -> some View {
        let run = store.interval
        let seg = run.current
        let seconds = Int((Double(run.remainingMs) / 1000).rounded(.up))
        // A phase that ran out (waiting for a tap, or the end of the run) reads as "time's up" on every face.
        let facePhase: TimerPhase = run.status == .running ? .running : (run.status == .paused ? .paused : .done)
        let segMs = Int64(max(seg?.seconds ?? 1, 1)) * 1000
        let progress = facePhase == .done ? 0 : min(max(Double(run.remainingMs) / Double(segMs), 0), 1)
        GeometryReader { geo in
            let dial = TimerChrome.fitDial(width: geo.size.width, height: geo.size.height, minSize: 140)
            let ctx = TimerFaceContext(
                dialSize: dial, availableWidth: geo.size.width, phase: facePhase, progress: progress,
                runGeneration: run.index, restartedFromDone: true, remainingMs: run.remainingMs,
                configuredSeconds: seg?.seconds ?? 0, animated: false, seconds: seconds,
                palette: palette, pageColor: pageColor, dark: dark
            )
            TimerFaceView(style: store.style, ctx: ctx, model: faceModel,
                          onPrimary: { store.intervalPrimary(); TimerHaptics.tap() },
                          onTick: { _ in })
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    @ViewBuilder private func liveTimeline(tints: IntervalTints) -> some View {
        let run = store.interval
        VStack(spacing: 10) {
            if isPixel {
                IntervalPixelTimeline(segments: run.segments, playedMs: run.elapsedMs, remainingMs: run.remainingMs,
                                      running: run.status == .running, tints: tints)
                IntervalPixelMeta(run: run, tints: tints)
            } else {
                IntervalTimelineBar(segments: run.segments, height: 8, playedMs: run.elapsedMs, colorOf: tints.of)
                meta(run, tints: tints)
            }
        }
    }

    private func primaryIcon(_ status: IntervalRunStatus) -> String {
        switch status {
        case .finished: "arrow.counterclockwise"
        case .running: "pause.fill"
        default: "play.fill"
        }
    }

    private func primaryTitle(_ status: IntervalRunStatus) -> String {
        switch status {
        case .finished: String(localized: "Restart")
        case .running: String(localized: "Pause")
        case .waiting: String(localized: "Continue")
        default: String(localized: "Resume")
        }
    }

    /// Stage / round on the left, the next phase on the right (Android IntervalRunMeta).
    private func meta(_ run: IntervalRunState, tints: IntervalTints) -> some View {
        let seg = run.current
        let finished = run.status == .finished
        let stageLabel: String? = seg.flatMap { s in
            s.stages > 1 ? (s.stageName.isEmpty ? String(localized: "Stage \(s.stage)") : s.stageName) : nil
        }
        let roundLabel: String? = seg.flatMap { s in
            s.rounds > 0 ? String(localized: "Round \(s.round)/\(s.rounds)") : nil
        }
        let total = TimerFormat.clock(Int(run.totalMs / 1000))
        let joined = [stageLabel, roundLabel].compactMap { $0 }.joined(separator: " · ")
        let left = finished
            ? String(localized: "Total \(total)")
            : (joined.isEmpty ? TimerFormat.clock(Int(run.elapsedMs / 1000)) + " / " + total : joined)
        return HStack {
            Text(left)
                .lineLimit(1)
            Spacer(minLength: 8)
            if !finished {
                if let next = run.next {
                    (Text("Next ")
                        + Text(next.kind.title).fontWeight(.semibold).foregroundColor(tints.ink(next.kind))
                        + Text(" " + TimerFormat.clock(next.seconds)))
                        .lineLimit(1)
                } else {
                    Text("Last one").lineLimit(1)
                }
            }
        }
        .font(.footnote)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .frame(height: 20)
    }
}

#Preview("Interval list") {
    let store = TimerStore()
    return NavigationStack {
        IntervalModePage(palette: TimerPalettes.all[0], pageColor: .white, dark: false, onEdit: { _ in })
    }
    .environmentObject(store)
}

#Preview("Timeline bar") {
    IntervalTimelineBar(segments: IntervalSequence.makeDefault().timeline(), height: 14, playedMs: 600_000)
        .padding()
}
