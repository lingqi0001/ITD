import SwiftUI

/// "New List" / "List Info" sheet (Android NewListSheet): New List | Templates segments when
/// creating, then name, List Type (Standard / Groceries / Smart List + Edit Filters), colour and icon.
struct ListEditorView: View {
    let listId: String?

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss

    private enum Tab: Hashable { case newList, templates }

    @State private var tab: Tab = .newList
    @State private var name: String = ""
    /// Android defaults a new list to Blue.
    @State private var colorArgb: UInt32 = 0xFF007AFF
    @State private var icon: String = ListEditorView.standardIcon
    @State private var listType = "standard"
    @State private var smartFilters = CustomSmartFilters().normalizedForEditing()
    @State private var isGroup = false
    @State private var loaded = false
    @State private var baseline: ListEditorBaseline?
    @State private var showDiscard = false
    @State private var showFilters = false
    /// Converting a list that holds reminders into a smart list would hide them, so the option is
    /// only offered for new lists, empty lists and lists that already are smart.
    @State private var canBecomeSmart = true

    @FocusState private var nameFocused: Bool

    private let initialType: String
    private let initialName: String
    private let initialFilters: CustomSmartFilters?

    static let standardIcon = "list.bullet"
    static let groceriesIcon = "carrot.fill"
    static let smartIcon = "line.3.horizontal.decrease.circle.fill"

    init(listId: String?, initialType: String = "standard", initialName: String = "",
         initialFilters: CustomSmartFilters? = nil) {
        self.listId = listId
        self.initialType = initialType
        self.initialName = initialName
        self.initialFilters = initialFilters
    }

    /// New smart list prefilled from tags (tag browser): "All Tags" or "#a, #b".
    static func newSmartList(tags: [String], anyTag: Bool) -> ListEditorView {
        var filters = CustomSmartFilters()
        let name: String
        if anyTag || tags.isEmpty {
            filters.tags = "AnyTag"
            name = String(localized: "All Tags")
        } else {
            filters.tags = "AllSelectedTags"
            filters.includedTags = tags
            name = tags.map { "#" + $0 }.joined(separator: ", ")
        }
        return ListEditorView(listId: nil, initialType: "smart_list", initialName: name, initialFilters: filters)
    }

    private var isEditing: Bool { listId != nil }
    private var isSmart: Bool { listType == "smart_list" }
    private var color: Color { Color(argb: colorArgb) }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var currentBaseline: ListEditorBaseline {
        ListEditorBaseline(name: name, color: colorArgb, icon: icon, type: listType,
                           filters: isSmart ? smartFilters : nil)
    }
    private var isDirty: Bool {
        guard let baseline else { return false }
        return baseline != currentBaseline
    }

    private struct ListEditorBaseline: Equatable {
        var name: String
        var color: UInt32
        var icon: String
        var type: String
        var filters: CustomSmartFilters?
    }

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 6)

    var body: some View {
        NavigationStack {
            Group {
                if isEditing {
                    form
                } else {
                    // Android: New List and Templates are two pages of a horizontal pager — swipe or tap the segments.
                    TabView(selection: $tab) {
                        form.tag(Tab.newList)
                        ListTemplatesView(embedded: true) { dismiss() }.tag(Tab.templates)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .animation(.snappy, value: tab)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if !isEditing {
                    Picker("", selection: $tab) {
                        Text("New List").tag(Tab.newList)
                        Text("Templates").tag(Tab.templates)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                    .background(Color(.systemGroupedBackground))
                }
            }
            .navigationTitle(isEditing ? Text("List Info") : Text("New List"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if isDirty { showDiscard = true } else { dismiss() } } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { save() } label: { Image(systemName: "checkmark") }
                        .disabled(tab != .newList || trimmedName.isEmpty)
                        .accessibilityLabel("Done")
                }
            }
            .onAppear(perform: loadIfNeeded)
            .interactiveDismissDisabled(isDirty)
            .confirmationDialog(isEditing ? Text("Discard Changes?") : Text("Are you sure you want to discard this new list?"),
                                isPresented: $showDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
            .sheet(isPresented: $showFilters) {
                SmartListFiltersView(initial: smartFilters) { smartFilters = $0 }
            }
        }
    }

    private var form: some View {
        Form {
            headerSection
            if !isGroup { listTypeSection }
            colorSection
            iconSection
        }
        .animation(.snappy, value: listType)
    }

    // MARK: - Header (preview + name)

    private var headerSection: some View {
        Section {
            VStack(spacing: 20) {
                Circle()
                    .fill(color.gradient)
                    .frame(width: 96, height: 96)
                    .overlay {
                        Image(systemName: icon)
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.18), radius: 2, x: 0, y: 1)
                    }
                    .shadow(color: color.opacity(0.45), radius: 10, x: 0, y: 4)
                    .accessibilityHidden(true)

                TextField("List Name", text: $name)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.done)
                    .focused($nameFocused)
                    .onSubmit { if !trimmedName.isEmpty { save() } }
                    .frame(height: 44)
                    .padding(.horizontal, 16)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    // MARK: - List type

    private var typeBinding: Binding<String> {
        Binding(get: { listType }, set: { next in
            // Android: swap the icon along with the type unless the user picked one of their own.
            let defaults = [Self.standardIcon, Self.groceriesIcon, Self.smartIcon]
            if defaults.contains(icon) || icon == Self.defaultIcon(for: listType) {
                icon = Self.defaultIcon(for: next)
            }
            listType = next
        })
    }

    static func defaultIcon(for type: String) -> String {
        switch type {
        case "grocery": groceriesIcon
        case "smart_list": smartIcon
        default: standardIcon
        }
    }

    private var typeBadgeSymbol: String {
        switch listType {
        case "grocery": "carrot.fill"
        case "smart_list": "line.3.horizontal.decrease"
        default: "list.bullet"
        }
    }

    private var listTypeSection: some View {
        Section {
            Picker(selection: typeBinding) {
                Section {
                    Text("Standard").tag("standard")
                    Text("Groceries").tag("grocery")
                }
                if canBecomeSmart {
                    Section {
                        Text("Smart List").tag("smart_list")
                    }
                }
            } label: {
                Label {
                    Text("List Type")
                } icon: {
                    SettingIcon(systemName: typeBadgeSymbol, color: color)
                }
            }
            .pickerStyle(.menu)

            if isSmart {
                Button { showFilters = true } label: {
                    HStack(spacing: 6) {
                        Spacer()
                        Text("Edit Filters").foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } footer: {
            switch listType {
            case "grocery": Text("Organize grocery items automatically using sections.")
            case "smart_list": Text("Organize using tags and other filters.")
            default: EmptyView()
            }
        }
    }

    // MARK: - Colors

    private var colorSection: some View {
        Section {
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(ListPalette.colors, id: \.self) { argb in
                    let selected = argb == colorArgb
                    Button {
                        colorArgb = argb
                    } label: {
                        Circle()
                            .fill(Color(argb: argb))
                            .frame(width: 36, height: 36)
                            .padding(4)
                            .overlay {
                                Circle()
                                    .strokeBorder(Color(.systemGray3), lineWidth: 3)
                                    .opacity(selected ? 1 : 0)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 6)
        }
    }

    // MARK: - Icons

    private var iconSection: some View {
        Section {
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(ListPalette.icons, id: \.self) { symbol in
                    let selected = symbol == icon
                    Button {
                        icon = symbol
                    } label: {
                        Circle()
                            .fill(selected ? color : Color(.secondarySystemFill))
                            .frame(width: 40, height: 40)
                            .overlay {
                                Image(systemName: symbol)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(selected ? Color.white : Color(.secondaryLabel))
                            }
                            .padding(2)
                            .overlay {
                                Circle()
                                    .strokeBorder(Color(.systemGray3), lineWidth: 2.5)
                                    .opacity(selected ? 1 : 0)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(symbol))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 6)
        }
    }

    // MARK: - Actions

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let listId, let list = store.list(id: listId) {
            name = list.name
            colorArgb = list.colorArgb
            icon = list.icon
            listType = list.isSmartList ? "smart_list" : (list.isGrocery ? "grocery" : "standard")
            smartFilters = (list.smartFilters ?? CustomSmartFilters()).normalizedForEditing()
            isGroup = list.isGroup
            canBecomeSmart = list.isSmartList || list.reminders.isEmpty
        } else {
            name = initialName
            listType = initialType
            icon = Self.defaultIcon(for: initialType)
            if let initialFilters { smartFilters = initialFilters.normalizedForEditing() }
            nameFocused = initialName.isEmpty
        }
        baseline = currentBaseline
    }

    private func save() {
        let finalName = trimmedName
        guard !finalName.isEmpty else { return }

        guard let listId, var list = store.list(id: listId) else {
            if isSmart {
                store.saveSmartList(id: nil, name: finalName, filters: smartFilters, colorArgb: colorArgb, icon: icon)
            } else {
                store.addList(name: finalName, colorArgb: colorArgb, icon: icon, listType: listType)
            }
            dismiss()
            return
        }

        list.name = finalName
        list.colorArgb = colorArgb
        list.icon = icon
        list.listType = listType
        list.smartFilters = isSmart ? smartFilters : nil
        store.updateList(list)
        dismiss()
    }
}

#Preview("New List") {
    ListEditorView(listId: nil)
        .environmentObject(ReminderStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("preview-reminders.json")))
}

#Preview("List Info") {
    let store = ReminderStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("preview-reminders-info.json"))
    store.addSection("Groceries", to: "reminders")
    return ListEditorView(listId: "reminders")
        .environmentObject(store)
}
