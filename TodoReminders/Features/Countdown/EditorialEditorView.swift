import SwiftUI
import UIKit

// Visual poster editor and the Skin sheet, ported from Android EditorialEditor.kt.

/// Width / height of the countdown detail card on this screen (Android posterAspect()). The poster is laid out at
/// this proportion and shown complete everywhere: the detail card, the editor and (narrower) the home carousel.
@MainActor
func editorialDetailAspect() -> CGFloat {
    let window = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows)
        .first { $0.isKeyWindow }
    let size = window?.bounds.size ?? CGSize(width: 390, height: 844)
    let insets = window?.safeAreaInsets ?? .zero
    let w = size.width - 32
    let h = size.height - (insets.top + 8 + 44 + 16) - (insets.bottom + 58)
    return min(max(w / max(h, w), 0.45), 0.8)
}

private enum EditorialDragTarget { case none, image, tape, text, note, handle }

/// Which edges a handle moves: -1 left / top, 1 right / bottom, 0 none.
private struct EditorialHandle: Equatable {
    let hx: Int
    let vy: Int

    static let all: [EditorialHandle] = [
        .init(hx: -1, vy: -1), .init(hx: 0, vy: -1), .init(hx: 1, vy: -1), .init(hx: 1, vy: 0),
        .init(hx: 1, vy: 1), .init(hx: 0, vy: 1), .init(hx: -1, vy: 1), .init(hx: -1, vy: 0),
    ]

    func point(in r: CGRect) -> CGPoint {
        CGPoint(x: hx == -1 ? r.minX : (hx == 1 ? r.maxX : r.midX),
                y: vy == -1 ? r.minY : (vy == 1 ? r.maxY : r.midY))
    }
}

private extension ERect {
    func resized(_ h: EditorialHandle, dx: CGFloat, dy: CGFloat, minW: CGFloat, minH: CGFloat) -> ERect {
        var n = self
        if h.hx == -1 { n.l = min(max(l + dx, 0), r - minW) }
        if h.hx == 1 { n.r = min(max(r + dx, l + minW), 1) }
        if h.vy == -1 { n.t = min(max(t + dy, 0), b - minH) }
        if h.vy == 1 { n.b = min(max(b + dy, t + minH), 1) }
        return n
    }
}

/// Live poster on top (drag text / note / tape, pan and pinch the photo), compact tools below. Every change saves.
struct EditorialEditorSheet: View {
    let item: CountdownItem
    let data: CountdownStyleData
    let photo: UIImage?

    @Environment(\.dismiss) private var dismiss
    @State private var layout: EditorialLayout
    @State private var selected: EditorialDragTarget = .text
    @State private var charsText: String
    @State private var drag: (target: EditorialDragTarget, handle: EditorialHandle?, last: CGSize)?
    @State private var pinchStartZoom: CGFloat?
    @State private var aspect: CGFloat = 0.6

    init(item: CountdownItem, data: CountdownStyleData, photo: UIImage?) {
        self.item = item
        self.data = data
        self.photo = photo
        let note = !item.descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let saved = EditorialStore.shared.layout(for: item.id, hasPhoto: item.imagePath != nil, hasNote: note)
        _layout = State(initialValue: saved)
        _charsText = State(initialValue: saved.titleMaxChars > 0 ? "\(saved.titleMaxChars)" : "")
    }

    private var content: EditorialContent { EditorialContent(item: item, data: data) }
    private var hasNote: Bool { !content.note.isEmpty }

    private func commit(_ l: EditorialLayout) {
        layout = l
        EditorialStore.shared.save(l, for: item.id)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                posterEditor
                    .frame(maxHeight: .infinity)
                    .frame(minHeight: 240)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                Text("Editorial.gestureHint")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                tools
                    .frame(height: 300)
            }
            .navigationTitle("Editorial.editLayout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "checkmark")
                    }
                    .accessibilityLabel(Text("Done"))
                    .appConfirmationButton()
                    .fontWeight(.semibold)
                }
                .pixelHidesGlass()
            }
        }
        .onAppear { aspect = editorialDetailAspect() }
    }

    // MARK: Poster with direct manipulation

    private var posterEditor: some View {
        EditorialPoster(content: content, layout: layout, argb: item.resolvedArgb, photo: photo)
            .overlay { GeometryReader { geo in manipulation(size: geo.size) } }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func manipulation(size: CGSize) -> some View {
        let touch: CGFloat = 22
        return Canvas { ctx, canvasSize in
            func box(_ r: ERect, active: Bool) {
                let pr = r.px(canvasSize)
                ctx.stroke(Path(pr), with: .color(Color(argb: 0xFF0A84FF).opacity(active ? 0.9 : 0.35)),
                           style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                guard active else { return }
                for h in EditorialHandle.all {
                    let c = h.point(in: pr)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(.white))
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(Color(argb: 0xFF0A84FF)))
                }
            }
            box(layout.textRect, active: selected == .text)
            if hasNote { box(layout.noteRect, active: selected == .note) }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard size.width > 0, size.height > 0 else { return }
                    if drag == nil {
                        drag = begin(at: value.startLocation, size: size, touch: touch)
                    }
                    guard let current = drag else { return }
                    let delta = CGSize(width: value.translation.width - current.last.width,
                                       height: value.translation.height - current.last.height)
                    drag?.last = value.translation
                    apply(delta, target: current.target, handle: current.handle, size: size)
                }
                .onEnded { _ in
                    if let current = drag, current.target != .none { commit(layout) }
                    drag = nil
                }
                .simultaneously(with: MagnifyGesture()
                    .onChanged { value in
                        guard photo != nil else { return }
                        let start = pinchStartZoom ?? layout.imageZoom
                        if pinchStartZoom == nil { pinchStartZoom = start }
                        layout.imageZoom = min(max(start * value.magnification, 1), 4)
                    }
                    .onEnded { _ in
                        pinchStartZoom = nil
                        commit(layout)
                    })
        )
    }

    private func begin(at p: CGPoint, size: CGSize, touch: CGFloat) -> (target: EditorialDragTarget, handle: EditorialHandle?, last: CGSize) {
        let l = layout
        let selRect = (selected == .note ? l.noteRect : l.textRect).px(size)
        let handle: EditorialHandle? = (selected == .text || (selected == .note && hasNote))
            ? EditorialHandle.all.first { hypot($0.point(in: selRect).x - p.x, $0.point(in: selRect).y - p.y) < touch }
            : nil
        let img = l.imageRect.px(size)
        let tapePt = CGPoint(x: img.minX + img.width * l.tapeX, y: img.minY)
        let target: EditorialDragTarget
        if handle != nil { target = .handle }
        else if l.tape && hypot(tapePt.x - p.x, tapePt.y - p.y) < touch * 1.4 { target = .tape }
        else if hasNote && l.noteRect.px(size).contains(p) { target = .note }
        else if l.textRect.px(size).contains(p) { target = .text }
        else if img.contains(p) { target = .image }
        else { target = .none }
        if target == .text || target == .note { selected = target }
        // A handle belongs to the box that was selected when the finger went down.
        return (target, handle, .zero)
    }

    private func apply(_ pan: CGSize, target: EditorialDragTarget, handle: EditorialHandle?, size: CGSize) {
        let dx = pan.width / size.width
        let dy = pan.height / size.height
        var l = layout
        let img = l.imageRect.px(size)
        switch target {
        case .handle:
            guard let handle else { return }
            if selected == .note {
                l.noteRect = l.noteRect.resized(handle, dx: dx, dy: dy, minW: 0.15, minH: 0.05)
            } else {
                l.textRect = l.textRect.resized(handle, dx: dx, dy: dy, minW: 0.18, minH: 0.08)
            }
        case .tape:
            l.tapeX = min(max(l.tapeX + pan.width / max(img.width, 1), 0), 1)
        case .note:
            l.noteRect = l.noteRect.offset(dx, dy)
        case .text:
            l.textRect = l.textRect.offset(dx, dy)
        case .image:
            // Dragging right reveals the left of the photo.
            let span = max(img.width * (l.imageZoom - 1 + 0.35), 1)
            let spanY = max(img.height * (l.imageZoom - 1 + 0.35), 1)
            l.imagePanX = min(max(l.imagePanX - pan.width * 2 / span, -1), 1)
            l.imagePanY = min(max(l.imagePanY - pan.height * 2 / spanY, -1), 1)
        case .none:
            return
        }
        layout = l
    }

    // MARK: Tools

    private var tools: some View {
        AppForm {
            Section("Editorial.template") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(EditorialTemplate.allCases) { t in
                            EditorialTemplateThumb(template: t, selected: layout.template == t, argb: item.resolvedArgb)
                                .onTapGesture { commit(EditorialDefaults.switchTemplate(layout, to: t)) }
                                .accessibilityAddTraits(layout.template == t ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Section("Editorial.shape") {
                Picker("Editorial.shape", selection: binding(\.shape)) {
                    Text("Editorial.shapeRect").tag(EditorialShape.rect)
                    Text("Editorial.shapeChamfer").tag(EditorialShape.chamfer)
                    Text("Editorial.shapeArch").tag(EditorialShape.arch)
                    Text("Editorial.shapeSlant").tag(EditorialShape.slant)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Section("Editorial.print") {
                Picker("Editorial.print", selection: binding(\.print)) {
                    Text("Editorial.printNone").tag(EditorialPrint.none)
                    Text("Editorial.printRiso").tag(EditorialPrint.riso)
                    Text("Editorial.printHalftone").tag(EditorialPrint.halftone)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Toggle("Editorial.tape", isOn: binding(\.tape))
            }
            Section("Editorial.alignment") {
                Picker("Editorial.alignment", selection: binding(\.align)) {
                    Text("Editorial.alignLeft").tag(EditorialAlign.start)
                    Text("Editorial.alignCenter").tag(EditorialAlign.center)
                    Text("Editorial.alignRight").tag(EditorialAlign.end)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Section {
                scaleRow("Editorial.sizeDays", \.daysScale)
                scaleRow("Editorial.sizeTitle", \.titleScale)
                scaleRow("Editorial.sizeDate", \.dateScale)
                LabeledContent("Editorial.charsPerLine") {
                    TextField("Editorial.auto", text: $charsText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                        .onChange(of: charsText) { _, v in
                            let digits = String(v.filter(\.isNumber).prefix(2))
                            if digits != v { charsText = digits; return }
                            var l = layout
                            l.titleMaxChars = min(max(Int(digits) ?? 0, 0), 60)
                            if l != layout { commit(l) }
                        }
                }
            }
            if hasNote {
                Section {
                    Toggle("Editorial.stickyNote", isOn: binding(\.noteSticky))
                    scaleRow("Editorial.sizeNote", \.noteScale)
                }
            }
            Section {
                Button("Editorial.reset") {
                    EditorialStore.shared.reset(item.id)
                    layout = EditorialStore.shared.layout(for: item.id, hasPhoto: item.imagePath != nil, hasNote: hasNote)
                    charsText = layout.titleMaxChars > 0 ? "\(layout.titleMaxChars)" : ""
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func binding<V>(_ path: WritableKeyPath<EditorialLayout, V>) -> Binding<V> {
        Binding(
            get: { layout[keyPath: path] },
            set: { value in
                var l = layout
                l[keyPath: path] = value
                commit(l)
            }
        )
    }

    private func scaleRow(_ label: LocalizedStringKey, _ path: WritableKeyPath<EditorialLayout, CGFloat>) -> some View {
        HStack(spacing: 12) {
            Text(label).frame(width: 96, alignment: .leading)
            Slider(value: binding(path), in: EditorialLayout.minScale...EditorialLayout.maxScale)
        }
    }
}

/// Schematic thumbnail of a composition: photo block and text lines on paper.
private struct EditorialTemplateThumb: View {
    let template: EditorialTemplate
    let selected: Bool
    let argb: UInt32

    var body: some View {
        let ep = EditorialPalette(argb: argb)
        let l = EditorialDefaults.forTemplate(template)
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(ep.paper)))
            ctx.fill(EditorialShapes.path(l.shape, l.imageRect.px(size)), with: .color(Color(ep.photoFill)))
            let tr = l.textRect.px(size)
            let big = CGRect(x: tr.minX, y: tr.minY + tr.height * 0.15, width: tr.width * 0.6, height: tr.height * 0.35)
            let bigX: CGFloat = {
                switch l.align {
                case .start: return tr.minX
                case .center: return tr.midX - big.width / 2
                case .end: return tr.maxX - big.width
                }
            }()
            let ink = Color(ep.ink)
            ctx.fill(Path(CGRect(x: bigX, y: big.minY, width: big.width, height: big.height * 0.7)), with: .color(ink))
            ctx.fill(Path(CGRect(x: bigX, y: tr.minY + tr.height * 0.66, width: big.width * 0.9, height: 2)), with: .color(ink.opacity(0.6)))
            ctx.fill(Path(CGRect(x: bigX, y: tr.minY + tr.height * 0.8, width: big.width * 0.6, height: 2)), with: .color(ink.opacity(0.4)))
        }
        .frame(width: 44, height: 76)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(selected ? Color.accentColor : Color.black.opacity(0.15), lineWidth: selected ? 2 : 0.5)
        }
        .contentShape(shape)
    }
}

/// Skin sheet behind the preview's Skin button: global texture weight plus the entry into the poster editor.
struct CountdownSkinSheet: View {
    let onEditPoster: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let prefs = CountdownSkinPrefs.shared
        NavigationStack {
            AppForm {
                Section {
                    Slider(
                        value: Binding(get: { prefs.textureWeight }, set: { prefs.setTextureWeight($0) }),
                        in: CountdownSkinPrefs.textureWeightRange
                    )
                } header: {
                    HStack {
                        Text("Editorial.textureWeight")
                        Spacer()
                        Button("Editorial.reset") { prefs.resetTextureWeight() }
                            .font(.footnote)
                            .textCase(nil)
                            .disabled(prefs.textureWeight == CountdownSkinPrefs.defaultTextureWeight)
                    }
                }
                Section {
                    Button {
                        onEditPoster()
                    } label: {
                        Label("Editorial.editLayout", systemImage: "rectangle.3.group")
                    }
                }
            }
            .navigationTitle("Editorial.skin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "checkmark")
                    }
                    .accessibilityLabel(Text("Done"))
                    .appConfirmationButton()
                    .fontWeight(.semibold)
                }
                .pixelHidesGlass()
            }
        }
        .presentationDetents([.height(260), .medium])
    }
}
