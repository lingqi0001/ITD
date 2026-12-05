import SwiftUI

/// Tag editor pushed from the reminder editor: chips of current tags, a "#tag" field and
/// suggestions from every tag already used in the store.
struct TagsEditorView: View {
    @Binding var tags: [String]
    @EnvironmentObject private var store: ReminderStore
    @State private var input: String = ""
    @FocusState private var inputFocused: Bool

    init(tags: Binding<[String]>) {
        self._tags = tags
    }

    private var suggestions: [String] {
        let query = Self.clean(input)
        return store.allTags.filter { tag in
            !tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
                && (query.isEmpty || tag.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        AppForm {
            if !tags.isEmpty {
                Section {
                    TagFlowLayout(spacing: 8) {
                        ForEach(tags, id: \.self) { tag in
                            chip(tag)
                        }
                    }
                    .padding(.vertical, 4)
                }.pixelFormSection()
            }

            Section {
                HStack(spacing: 4) {
                    Text(verbatim: "#")
                        .foregroundStyle(.secondary)
                    TextField("Add Tag", text: $input)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($inputFocused)
                        .onSubmit {
                            commit(input)
                            input = ""
                        }
                }
            } footer: {
                Text("Tags help you organize and find your reminders.")
            }.pixelFormSection()

            if !suggestions.isEmpty {
                Section("Suggestions") {
                    ForEach(suggestions, id: \.self) { tag in
                        Button {
                            commit(tag)
                            input = ""
                        } label: {
                            Text("#" + tag)
                                .foregroundStyle(.primary)
                        }
                    }
                }.pixelFormSection()
            }
        }
        .navigationTitle("Tags")
        .menusPixelPage(title: "Tags")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: input) { _, newValue in
            // A space or comma finishes the current tag, like Apple Reminders.
            guard newValue.contains(where: { $0 == " " || $0 == "," || $0 == "\n" }) else { return }
            let parts = newValue.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\n" })
            let endsWithSeparator = newValue.last.map { $0 == " " || $0 == "," || $0 == "\n" } ?? false
            let finished: [Substring] = endsWithSeparator ? Array(parts) : Array(parts.dropLast())
            for part in finished { commit(String(part)) }
            input = endsWithSeparator ? "" : String(parts.last ?? "")
        }
    }

    private func chip(_ tag: String) -> some View {
        HStack(spacing: 4) {
            Text("#" + tag)
                .font(.subheadline)
            Button {
                withAnimation { tags.removeAll { $0 == tag } }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Remove Tag"))
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .pixelAwareBackground(Color(uiColor: .systemGray5), in: Capsule())
    }

    private func commit(_ raw: String) {
        let tag = Self.clean(raw)
        guard !tag.isEmpty else { return }
        guard !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else { return }
        withAnimation { tags.append(tag) }
    }

    /// Trims whitespace and any leading "#" (tags are stored without the hash, same as Android).
    static func clean(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix("#") { s.removeFirst() }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Simple wrapping layout used for tag chips.
struct TagFlowLayout: Layout {
    var spacing: CGFloat = 8

    init(spacing: CGFloat = 8) {
        self.spacing = spacing
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

#Preview {
    NavigationStack {
        TagsEditorView(tags: .constant(["work", "home", "errands"]))
    }
    .environmentObject(ReminderStore())
}
