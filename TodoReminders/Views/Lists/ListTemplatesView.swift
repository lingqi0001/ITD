import SwiftUI

struct ListTemplatesView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: ListTemplate?
    @State private var pendingDelete: ListTemplate?
    @State private var sharingTemplate: ListTemplate?
    @State private var listName = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.templates) { template in
                    Button {
                        listName = template.snapshot.name
                        selected = template
                    } label: {
                        HStack(spacing: 12) {
                            ListIconCircle(color: template.snapshot.color, systemImage: template.snapshot.icon)
                            VStack(alignment: .leading) {
                                Text(template.snapshot.name).foregroundStyle(.primary)
                                Text("\(template.snapshot.reminders.count) Reminders")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "plus.circle").foregroundStyle(.blue)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { pendingDelete = template } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button { sharingTemplate = template } label: {
                            Label("Share Template", systemImage: "square.and.arrow.up")
                        }
                        Button(role: .destructive) { pendingDelete = template } label: {
                            Label("Delete Template", systemImage: "trash")
                        }
                    }
                }
            }
            .overlay {
                if store.templates.isEmpty {
                    ContentUnavailableView("No Templates", systemImage: "doc.on.doc",
                        description: Text("Save a list as a template from its menu."))
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle("Templates")
            .sheet(item: $sharingTemplate) { TemplateShareSheet(template: $0) }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
            }
            .alert("New List from Template", isPresented: Binding(
                get: { selected != nil }, set: { if !$0 { selected = nil } }
            )) {
                TextField("List Name", text: $listName)
                Button("Cancel", role: .cancel) { selected = nil }
                Button("Create") {
                    if let template = selected { _ = store.createList(from: template.id, name: listName) }
                    selected = nil
                }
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
}
