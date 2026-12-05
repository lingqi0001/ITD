import SwiftUI
import UIKit

/// The same declarative menu content feeds the system Menu and the pixel presentation.
/// Buttons keep their original action, disabled state, role, labels and dynamic conditions.
struct AppMenu<Content: View, Label: View>: View {
    private let content: () -> Content
    private let label: Label
    @Environment(\.isPixel) private var isPixel
    @Environment(\.pixelMenuPresenter) private var parentMenu
    @Environment(\.self) private var environment
    @StateObject private var presenter = PixelMenuPresenter()
    @StateObject private var source = PixelMenuSource()

    init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content
        self.label = label()
    }

    var body: some View {
        Group {
            if isPixel, let parentMenu {
                Button { parentMenu.push(content: content(), heading: label) } label: {
                    HStack(spacing: 12) {
                        label.frame(maxWidth: .infinity, alignment: .leading)
                        PixelSymbol("chevron.right", rows: 7, cell: 1.5)
                    }
                }
                .buttonStyle(PixelMenuDirectStyle())
            } else if isPixel {
                Button {
                    guard let view = source.view else { return }
                    presenter.present(from: view, environment: environment, content: content())
                } label: { label }
                .buttonStyle(PixelMenuTriggerStyle())
                .background(PixelMenuSourceRegistration(source: source))
            } else {
                SwiftUI.Menu(content: content, label: { label })
            }
        }
        .onDisappear {
            let menu = presenter, anchor = source
            DispatchQueue.main.async {
                if anchor.view?.window == nil { menu.cancel() }
            }
        }
        .onChange(of: isPixel) { _, _ in presenter.cancel() }
    }
}

extension AppMenu where Label == Text {
    init(_ title: LocalizedStringKey, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content, label: { Text(title) })
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content, label: { Text(title) })
    }
}

private struct PixelMenuTriggerStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed && enabled
        return configuration.label
            .padding(.horizontal, 8)
            .frame(minWidth: 44, minHeight: 44)
            .background(PixelPanelBackground(style: down ? .sunken : .raised, shadow: !down))
            .offset(y: down ? 2 : 0)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}

struct AppMenuDivider: View {
    @Environment(\.pixelMenuPresenter) private var presenter
    @PixelTheme private var px
    var body: some View {
        if presenter != nil {
            PixelDottedRule(color: px.inkDim.opacity(0.7)).padding(.horizontal, 10).padding(.vertical, 6)
        } else { Divider() }
    }
}

/// Menu sections are views in both renderers. The pixel renderer supplies its own separator
/// instead of depending on Form/List-specific Section layout.
struct AppMenuSection<Content: View, Header: View, Footer: View>: View {
    private let content: Content
    private let header: Header
    private let footer: Footer
    @Environment(\.pixelMenuPresenter) private var presenter
    @PixelTheme private var px

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content(); self.header = header(); self.footer = footer()
    }

    var body: some View {
        if presenter != nil {
            VStack(alignment: .leading, spacing: 0) {
                AppMenuDivider()
                header.font(.footnote).foregroundStyle(px.inkDim).padding(.horizontal, 12)
                content
                footer.font(.footnote).foregroundStyle(px.inkDim).padding(.horizontal, 12)
            }
        } else {
            Section { content } header: { header } footer: { footer }
        }
    }
}

extension AppMenuSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) { self.init(content: content, header: { EmptyView() }, footer: { EmptyView() }) }
}
extension AppMenuSection where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}
extension AppMenuSection where Header == Text, Footer == EmptyView {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title) }, footer: { EmptyView() })
    }
    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title) }, footer: { EmptyView() })
    }
}

struct AppMenuControlGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.pixelMenuPresenter) private var presenter
    var body: some View {
        if presenter != nil { VStack(alignment: .leading, spacing: 0, content: content) }
        else { ControlGroup(content: content) }
    }
}

private struct PixelMenuSelection {
    let contains: (AnyHashable) -> Bool
    let select: (AnyHashable) -> Void
}
private struct PixelMenuSelectionKey: EnvironmentKey {
    static let defaultValue: PixelMenuSelection? = nil
}
private struct PixelMenuPickerSubmenuKey: EnvironmentKey {
    static let defaultValue = false
}
private extension EnvironmentValues {
    var pixelMenuSelection: PixelMenuSelection? {
        get { self[PixelMenuSelectionKey.self] }
        set { self[PixelMenuSelectionKey.self] = newValue }
    }
    var pixelMenuPickerIsSubmenu: Bool {
        get { self[PixelMenuPickerSubmenuKey.self] }
        set { self[PixelMenuPickerSubmenuKey.self] = newValue }
    }
}

/// Menu-backed pickers use the same binding and tagged labels in both skins. Text input,
/// date pickers and other platform editors elsewhere remain native.
struct AppMenuPicker<Selection: Hashable, Content: View, Label: View>: View {
    @Binding private var selection: Selection
    private let content: () -> Content
    private let label: Label
    @Environment(\.isPixel) private var isPixel
    @Environment(\.pixelMenuPresenter) private var presenter
    @Environment(\.pixelMenuPickerIsSubmenu) private var isSubmenu

    init(selection: Binding<Selection>, @ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label) {
        self._selection = selection; self.content = content; self.label = label()
    }

    var body: some View {
        if isPixel {
            let binding = $selection
            let context = PixelMenuSelection(contains: { $0 == AnyHashable(binding.wrappedValue) }, select: { value in
                if let typed = value.base as? Selection { binding.wrappedValue = typed }
            })
            if presenter != nil && !isSubmenu {
                // A Picker nested in a Menu normally contributes its choices directly.
                // Do not add a second identical "Sort By" submenu to the existing one.
                VStack(alignment: .leading, spacing: 0) {
                    content().environment(\.pixelMenuSelection, context)
                }
            } else {
                AppMenu {
                    content().environment(\.pixelMenuSelection, context)
                        .environment(\.pixelMenuPickerIsSubmenu, false)
                } label: { label }
            }
        } else {
            Picker(selection: $selection, content: content, label: { label })
        }
    }

    func pickerStyle(_ style: MenuPickerStyle) -> some View {
        modifier(PixelMenuPickerSubmenuModifier(style: style))
    }
}

private struct PixelMenuPickerSubmenuModifier: ViewModifier {
    let style: MenuPickerStyle
    func body(content: Content) -> some View {
        content.pickerStyle(style).environment(\.pixelMenuPickerIsSubmenu, true)
    }
}
extension AppMenuPicker where Label == Text {
    init(_ title: LocalizedStringKey, selection: Binding<Selection>, @ViewBuilder content: @escaping () -> Content) {
        self.init(selection: selection, content: content, label: { Text(title) })
    }
    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, selection: Binding<Selection>, @ViewBuilder content: @escaping () -> Content) {
        self.init(selection: selection, content: content, label: { Text(title) })
    }
}

private struct PixelMenuChoice<Value: Hashable>: ViewModifier {
    let value: Value
    @Environment(\.pixelMenuSelection) private var selection
    func body(content: Content) -> some View {
        if let selection {
            Button { selection.select(AnyHashable(value)) } label: {
                HStack {
                    content.frame(maxWidth: .infinity, alignment: .leading)
                    if selection.contains(AnyHashable(value)) { Image(systemName: "checkmark") }
                }
            }
        } else { content }
    }
}
extension View {
    func appMenuTag<Value: Hashable>(_ value: Value) -> some View {
        modifier(PixelMenuChoice(value: value)).tag(value)
    }
}

/// Native sharing must be presented by the source page after the transient menu has gone.
/// SwiftUI ShareLink's own presentation state would otherwise disappear with the menu host.
struct AppMenuShareLink<Label: View>: View {
    private enum Payload {
        case text(String), url(URL), calendar(CalendarICSDocument)
    }
    private let payload: Payload
    private let label: Label
    @Environment(\.pixelMenuPresenter) private var presenter

    init(item: String, @ViewBuilder label: () -> Label) { payload = .text(item); self.label = label() }
    init(item: URL, @ViewBuilder label: () -> Label) { payload = .url(item); self.label = label() }
    init(item: CalendarICSDocument, @ViewBuilder label: () -> Label) { payload = .calendar(item); self.label = label() }

    var body: some View {
        if let presenter {
            Button { share(using: presenter) } label: { label }
                .buttonStyle(PixelMenuDirectStyle())
        } else {
            switch payload {
            case .text(let text): ShareLink(item: text, label: { label })
            case .url(let url): ShareLink(item: url, label: { label })
            case .calendar(let document): ShareLink(item: document, preview: SharePreview(document.name), label: { label })
            }
        }
    }

    private func share(using presenter: PixelMenuPresenter) {
        switch payload {
        case .text(let text): presenter.share([text])
        case .url(let url): presenter.share([url])
        case .calendar(let document):
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            // Use a last-path-component filename, keeping the generated file inside its own temporary folder.
            let name = (document.fileName as NSString).lastPathComponent
            let url = directory.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data(document.text.utf8).write(to: url, options: .atomic)
                presenter.share([url]) { try? FileManager.default.removeItem(at: directory) }
            } catch {
                try? FileManager.default.removeItem(at: directory)
                // Text remains shareable even if writing the optional file representation fails.
                presenter.share([document.text])
            }
        }
    }
}
