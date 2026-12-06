import SwiftUI

struct ListTemplatesView: View {
    /// Shown inside the New List sheet's Templates segment (Android NewListSheet pager): no own
    /// navigation bar, and `onCreated` closes the host sheet once a list is made.
    var embedded = false
    var onCreated: (() -> Void)? = nil

    @EnvironmentObject private var store: ReminderStore
    @ObservedObject private var cloudRegion = CloudServiceRegion.shared
    @EnvironmentObject private var sharing: SharingService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    @State private var selected: ListTemplate?
    @State private var pendingDelete: ListTemplate?
    @State private var sharingTemplate: ListTemplate?
    @State private var editingTemplate: ListTemplate?
    @State private var editMode: EditMode = .inactive
    @State private var listName = ""

    var body: some View {
        if embedded {
            templatesList
        } else {
            NavigationStack {
                templatesList
                    .navigationTitle("Templates")
                    .menusPixelPage(title: "Templates")
                    .navigationBarTitleDisplayMode(.inline)
                    .environment(\.editMode, $editMode)
                    .toolbar {
                        AppToolbarItemGroup(placement: .topBarLeading) { Button("Done") { dismiss() } }
                        .pixelHidesGlass()
                        AppToolbarItemGroup(placement: .topBarTrailing, showsBackground: !editMode.isEditing) {
                            Group {
                                if editMode.isEditing {
                                    EditButton().appConfirmationButton()
                                } else {
                                    EditButton()
                                }
                            }.disabled(store.templates.isEmpty)
                        }
                        .pixelHidesGlass()
                    }
            }
        }
    }

    private var templatesList: some View {
            List {
                ForEach(store.templates) { template in
                    HStack(spacing: 12) {
                        Button {
                            listName = template.snapshot.name
                            selected = template
                        } label: {
                            HStack(spacing: 12) {
                            ListIconCircle(color: template.snapshot.color, systemImage: template.snapshot.icon, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.snapshot.name).foregroundStyle(.primary).lineLimit(1)
                                if cloudRegion.isAvailable, sharing.templateStates[template.id]?.isShared == true {
                                    Text("Template Shared").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(editMode.isEditing)
                        if !editMode.isEditing {
                            AppMenu {
                                Button { editingTemplate = template } label: { Label("Edit Template", systemImage: "pencil") }
                                if cloudRegion.isAvailable {
                                    Button { sharingTemplate = template } label: {
                                        Label(sharing.templateStates[template.id]?.isShared == true ? "Manage Link" : "Share Template", systemImage: "square.and.arrow.up")
                                    }
                                }
                                Button(role: .destructive) { pendingDelete = template } label: { Label("Delete Template", systemImage: "trash").foregroundStyle(.red) }
                            } label: { Image(systemName: "info.circle").foregroundStyle(.blue) }
                                .accessibilityLabel("Template Info")
                        }
                    }
                    .frame(minHeight: 44)
                    .swipeActions {
                        Button(role: .destructive) { pendingDelete = template } label: {
                            ListPixelSwipeLabel(title: "Delete", systemImage: "trash.fill")
                        }
                    }
                    .listPixelRowRule(inset: 12)
                    .appContextMenu {
                        Button { editingTemplate = template } label: {
                            Label("Edit Template", systemImage: "pencil")
                        }
                        if cloudRegion.isAvailable {
                            Button { sharingTemplate = template } label: {
                                Label("Share Template", systemImage: "square.and.arrow.up")
                            }
                        }
                        ContextMenuDeleteButton("Delete Template") { pendingDelete = template }
                    }
                }
                .onMove { store.moveTemplates(from: $0, to: $1) }
                .onDelete { offsets in
                    if let index = offsets.first { pendingDelete = store.templates[index] }
                }
                if !store.templates.isEmpty && !editMode.isEditing {
                    Text("Select a template to create a list.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(isPixel ? .hidden : .automatic)
            .background { if isPixel { px.track.ignoresSafeArea() } }
            .overlay {
                if store.templates.isEmpty {
                    if isPixel {
                        VStack(spacing: 14) {
                            PixelSymbol("doc.on.doc", color: px.inkDim, rows: 20, cell: 2)
                            ListPixelEmptyState(text: String(localized: "No Templates"))
                            Text("Save a list as a template from its menu.")
                                .font(.footnote).foregroundStyle(px.inkDim).multilineTextAlignment(.center)
                        }
                        .allowsHitTesting(false)
                    } else {
                        ContentUnavailableView("No Templates", systemImage: "doc.on.doc",
                            description: Text("Save a list as a template from its menu."))
                            .allowsHitTesting(false)
                    }
                }
            }
            .sheet(item: $sharingTemplate) { TemplateShareSheet(template: $0).appStores() }
            .sheet(item: $editingTemplate) { TemplateEditorView(template: $0).appStores() }
            .environment(\.editMode, $editMode)
            .alert("Name List", isPresented: Binding(
                get: { selected != nil }, set: { if !$0 { selected = nil } }
            )) {
                TextField("List Name", text: $listName)
                Button("Cancel", role: .cancel) { selected = nil }
                Button("Create") {
                    var created = false
                    if let template = selected { created = store.createList(from: template.id, name: listName) != nil }
                    selected = nil
                    if created { onCreated?() }
                }.disabled(listName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .confirmationDialog("Delete template?", isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ), titleVisibility: .visible) {
                Button("Delete Template", role: .destructive) {
                    if let template = pendingDelete { store.deleteTemplate(template.id) }
                    pendingDelete = nil
                }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("Lists already created from this template will be kept.")
            }
    }
}

/// Edits a snapshot without changing the original list or dropping reminder fields.
private struct TemplateEditorView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ListTemplate
    @State private var newTitle = ""
    @State private var editingReminderID: String?
    @State private var newSection = ""
    @State private var listName = ""
    @State private var showCreate = false
    @State private var showDiscard = false
    private let original: ListTemplate

    init(template: ListTemplate) { original = template; _draft = State(initialValue: template) }

    var body: some View {
        NavigationStack {
            AppForm {
                Section("Template") {
                    TextField("List Name", text: $draft.snapshot.name)
                    Picker("Icon", selection: $draft.snapshot.icon) {
                        ForEach(ListPalette.icons, id: \.self) { icon in
                            Image(systemName: icon).tag(icon)
                        }
                    }
                }.pixelFormSection()
                Section("Color") {
                    UnifiedColorPickerRows(argb: $draft.snapshot.colorArgb)
                }.pixelFormSection()
                Section("Sections") {
                    ForEach($draft.snapshot.sections) { $section in
                        TextField("Section Name", text: $section.title)
                    }
                    .onDelete { offsets in
                        let ids = Set(offsets.map { draft.snapshot.sections[$0].id })
                        for i in draft.snapshot.reminders.indices where draft.snapshot.reminders[i].sectionId.map({ ids.contains($0) }) == true {
                            draft.snapshot.reminders[i].sectionId = nil
                        }
                        draft.snapshot.sections.remove(atOffsets: offsets)
                    }
                    .onMove { draft.snapshot.sections.move(fromOffsets: $0, toOffset: $1) }
                    HStack {
                        TextField("New Section", text: $newSection)
                        Button("Add") {
                            let title = newSection.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !title.isEmpty { draft.snapshot.sections.append(ListSection(title: title)); newSection = "" }
                        }.disabled(newSection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.pixelFormSection()
                Section("Reminders") {
                    ForEach(draft.snapshot.reminders) { reminder in
                        Button { editingReminderID = reminder.id } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "circle").foregroundStyle(draft.snapshot.color)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(reminder.title).foregroundStyle(.primary)
                                    if let id = reminder.sectionId, let section = draft.snapshot.sections.first(where: { $0.id == id }) {
                                        Text(section.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "info.circle").foregroundStyle(.blue)
                            }
                        }
                    }
                    .onDelete { draft.snapshot.reminders.remove(atOffsets: $0) }
                    .onMove { draft.snapshot.reminders.move(fromOffsets: $0, toOffset: $1) }
                    HStack {
                        TextField("New Reminder", text: $newTitle)
                        Button("Add") {
                            let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !title.isEmpty { draft.snapshot.reminders.append(Reminder(title: title)); newTitle = "" }
                        }.disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.pixelFormSection()
                Section {
                    Button("Create List from Template") { listName = draft.snapshot.name; showCreate = true }
                }.pixelFormSection()
            }
            .navigationTitle("Edit Template")
            .menusPixelPage(title: "Edit Template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if draft != original { showDiscard = true } else { dismiss() } } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Close"))
                        .tint(.primary)
                        .keyboardShortcut(.cancelAction)
                        .discardChangesPopover(isPresented: $showDiscard) { dismiss() }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { store.updateTemplate(draft); dismiss() }
                        .appConfirmationButton()
                        .disabled(draft.snapshot.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .pixelHidesGlass()
            }
            .interactiveDismissDisabled(draft != original)
            .alert("Name List", isPresented: $showCreate) {
                TextField("List Name", text: $listName)
                Button("Cancel", role: .cancel) {}
                Button("Create") { store.updateTemplate(draft); _ = store.createList(from: draft.id, name: listName); dismiss() }
                    .disabled(listName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .sheet(isPresented: Binding(get: { editingReminderID != nil }, set: { if !$0 { editingReminderID = nil } })) {
                Group {
                    if let id = editingReminderID, let index = draft.snapshot.reminders.firstIndex(where: { $0.id == id }) {
                        TemplateReminderEditor(reminder: $draft.snapshot.reminders[index], sections: draft.snapshot.sections)
                    }
                }
                .appStores()
            }
        }
    }
}

private struct TemplateReminderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var reminder: Reminder
    let sections: [ListSection]
    @State private var draft: Reminder
    @State private var showDiscard = false

    init(reminder: Binding<Reminder>, sections: [ListSection]) {
        _reminder = reminder
        self.sections = sections
        _draft = State(initialValue: reminder.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            AppForm {
                Section {
                    TextField("Title", text: $draft.title)
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                    TextField("URL", text: $draft.url).textInputAutocapitalization(.never).keyboardType(.URL)
                }.pixelFormSection()
                ReminderDetailFields(draft: $draft)
                if !sections.isEmpty {
                    Picker("Section", selection: $draft.sectionId) {
                        Text("None").tag(String?.none)
                        ForEach(sections) { section in Text(section.title).tag(Optional(section.id)) }
                    }
                }
                SubtasksSection(subtasks: $draft.subtasks)
            }
            .navigationTitle("Details").navigationBarTitleDisplayMode(.inline)
            .menusPixelPage()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if draft != reminder { showDiscard = true } else { dismiss() } } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Close"))
                        .tint(.primary)
                        .keyboardShortcut(.cancelAction)
                        .discardChangesPopover(isPresented: $showDiscard) { dismiss() }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { reminder = draft; dismiss() }
                        .appConfirmationButton()
                        .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .pixelHidesGlass()
            }
            .interactiveDismissDisabled(draft != reminder)
        }
    }
}
