import SwiftUI

/// Apple Reminders "New List" / "List Info" sheet, including the Android grocery-list type.
struct ListEditorView: View {
    let listId: String?

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var colorArgb: UInt32 = ListPalette.defaultArgb
    @State private var icon: String = "list.bullet"
    @State private var listType = "standard"
    @State private var sections: [ListSection] = []
    @State private var originalSections: [ListSection] = []
    @State private var isGroup = false
    @State private var loaded = false
    @State private var baseline: ListEditorBaseline?
    @State private var showDiscard = false

    @FocusState private var nameFocused: Bool
    @FocusState private var focusedSectionId: String?

    init(listId: String?) {
        self.listId = listId
    }

    private var isEditing: Bool { listId != nil }
    private var color: Color { Color(argb: colorArgb) }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isDirty: Bool {
        guard let baseline else { return false }
        return baseline != ListEditorBaseline(name: name, color: colorArgb, icon: icon, type: listType, sections: sections)
    }

    private struct ListEditorBaseline: Equatable {
        var name: String
        var color: UInt32
        var icon: String
        var type: String
        var sections: [ListSection]
    }

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 6)

    var body: some View {
        NavigationStack {
            Form {
                headerSection
                if !isGroup { listTypeSection }
                colorSection
                iconSection
                if isEditing && !isGroup && listType == "standard" {
                    sectionsSection
                }
            }
            .navigationTitle(isEditing ? Text("List Info") : Text("New List"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if isDirty { showDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save() }
                        .fontWeight(.bold)
                        .disabled(trimmedName.isEmpty)
                }
            }
            .onAppear(perform: loadIfNeeded)
            .interactiveDismissDisabled(isDirty)
            .confirmationDialog("Discard Changes?", isPresented: $showDiscard) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
        }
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

                HStack(spacing: 8) {
                    TextField("List Name", text: $name)
                        .font(.title2.bold())
                        .foregroundStyle(color)
                        .multilineTextAlignment(.center)
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .onSubmit { if !trimmedName.isEmpty { save() } }
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 36)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .trailing) {
                    if !name.isEmpty {
                        Button {
                            name = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.body)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 10)
                        .accessibilityLabel("Clear")
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Colors

    private var listTypeSection: some View {
        Section {
            Picker("List Type", selection: $listType) {
                Text("Standard").tag("standard")
                Text("Grocery").tag("grocery")
            }
            .pickerStyle(.segmented)
        } footer: {
            if listType == "grocery" {
                Text("Grocery items are automatically grouped by aisle.")
            }
        }
    }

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

    // MARK: - Sections

    private var sectionsSection: some View {
        Section {
            ForEach($sections) { $section in
                TextField("Section Name", text: $section.title)
                    .focused($focusedSectionId, equals: section.id)
            }
            .onDelete { offsets in
                sections.remove(atOffsets: offsets)
            }
            .onMove { source, destination in
                sections.move(fromOffsets: source, toOffset: destination)
            }

            Button {
                let new = ListSection(title: "")
                sections.append(new)
                focusedSectionId = new.id
            } label: {
                Label("Add Section", systemImage: "plus.circle.fill")
            }
        } header: {
            Text("Sections")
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
            listType = list.listType == "grocery" ? "grocery" : "standard"
            sections = list.sections
            originalSections = list.sections
            isGroup = list.isGroup
        } else {
            nameFocused = true
        }
        baseline = ListEditorBaseline(name: name, color: colorArgb, icon: icon, type: listType, sections: sections)
    }

    private func save() {
        let finalName = trimmedName
        guard !finalName.isEmpty else { return }

        guard let listId, store.list(id: listId) != nil else {
            store.addList(name: finalName, colorArgb: colorArgb, icon: icon, listType: listType)
            dismiss()
            return
        }

        if var list = store.list(id: listId) {
            list.name = finalName
            list.colorArgb = colorArgb
            list.icon = icon
            list.listType = listType
            if !isGroup && listType == "standard" {
                let updatedSections = sections.compactMap { section -> ListSection? in
                    let title = section.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { return nil }
                    var result = section
                    result.title = title
                    return result
                }
                let keptIDs = Set(updatedSections.map(\.id))
                for index in list.reminders.indices {
                    if let sectionID = list.reminders[index].sectionId, !keptIDs.contains(sectionID) {
                        list.reminders[index].sectionId = nil
                    }
                }
                list.sections = updatedSections
            }
            store.updateList(list)
        }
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
