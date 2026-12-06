import Contacts
import SwiftUI

/// A contact birthday kept separate from CNContact so it can safely cross the
/// permission/read boundary and be previewed in SwiftUI.
struct ContactBirthday: Identifiable, Hashable {
    let contactIdentifier: String
    let name: String
    let month: Int
    let day: Int
    let year: Int?

    var id: String { "\(contactIdentifier)|\(month)|\(day)" }

    func nextDate(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        let currentYear = calendar.component(.year, from: today)
        func date(in year: Int) -> Date? {
            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = day
            // Contacts can contain Feb 29 without a year. In non-leap years,
            // Apple Calendar conventionally shows that birthday on Feb 28.
            if let exact = calendar.date(from: components) { return calendar.startOfDay(for: exact) }
            if month == 2 && day == 29 {
                components.day = 28
                return calendar.date(from: components).map(calendar.startOfDay(for:))
            }
            return nil
        }
        guard let thisYear = date(in: currentYear) else { return today }
        return thisYear < today ? (date(in: currentYear + 1) ?? thisYear) : thisYear
    }

    var displayDate: String {
        nextDate().formatted(date: .abbreviated, time: .omitted)
    }

    var title: String { String(localized: "\(name)'s Birthday") }
}

/// Native counterpart to Android's BirthdayImportFlow: explicit permission,
/// a reviewable selection, and one yearly date-only countdown per chosen contact.
struct CalendarBirthdayImportView: View {
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.dismiss) private var dismiss

    @State private var candidates: [ContactBirthday] = []
    @State private var selectedIds = Set<String>()
    @State private var loading = true
    @State private var accessDenied = false
    @State private var readError: String?

    private let contactStore = CNContactStore()

    private var allSelected: Bool { !candidates.isEmpty && selectedIds.count == candidates.count }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("Loading Birthdays…")
                } else if accessDenied {
                    ContentUnavailableView(
                        "Contacts Access Needed",
                        systemImage: "person.crop.circle.badge.exclamationmark",
                        description: Text("Allow access to Contacts in Settings to import birthdays.")
                    )
                } else if let readError {
                    ContentUnavailableView(
                        "Couldn’t Read Birthdays",
                        systemImage: "exclamationmark.triangle",
                        description: Text(readError)
                    )
                } else if candidates.isEmpty {
                    ContentUnavailableView(
                        "No New Birthdays",
                        systemImage: "birthday.cake",
                        description: Text("There are no contact birthdays that have not already been imported.")
                    )
                } else {
                    List {
                        Section {
                            HStack {
                                Text("\(selectedIds.count) of \(candidates.count) selected")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button(allSelected ? "Deselect All" : "Select All") {
                                    selectedIds = allSelected ? [] : Set(candidates.map(\.id))
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        Section {
                            ForEach(candidates) { candidate in
                                Button {
                                    if selectedIds.contains(candidate.id) { selectedIds.remove(candidate.id) }
                                    else { selectedIds.insert(candidate.id) }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: selectedIds.contains(candidate.id) ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(selectedIds.contains(candidate.id) ? Color.accentColor : Color.secondary)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(candidate.name).foregroundStyle(.primary)
                                            Text(candidate.displayDate).font(.subheadline).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if let year = candidate.year {
                                            Text("\(max(0, Calendar.current.component(.year, from: candidate.nextDate()) - year))")
                                                .font(.subheadline.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        } footer: {
                            Text("Birthdays are imported as yearly, date-only countdowns.")
                        }
                    }
                    .appGroupedListStyle()
                }
            }
            .navigationTitle("Import Birthdays")
            .menusPixelPage(title: "Import Birthdays")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        countdownStore.importContactBirthdays(candidates.filter { selectedIds.contains($0.id) })
                        dismiss()
                    }
                        .appConfirmationButton()
                    .fontWeight(.semibold)
                    .disabled(selectedIds.isEmpty || loading)
                }
                .pixelHidesGlass()
            }
        }
        .task { await load() }
    }

    @MainActor
    private func load() async {
        let granted: Bool
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized:
            granted = true
        case .notDetermined:
            granted = await requestContactsAccess()
        default:
            granted = false
        }
        guard granted else {
            loading = false
            accessDenied = true
            return
        }

        do {
            let importedTitles = Set(countdownStore.items.map { $0.reminder.title })
            let loaded = try readBirthdays()
                .filter { !importedTitles.contains($0.title) }
                .sorted { $0.nextDate() < $1.nextDate() }
            candidates = loaded
            selectedIds = Set(loaded.map(\.id))
        } catch {
            readError = error.localizedDescription
        }
        loading = false
    }

    private func requestContactsAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            contactStore.requestAccess(for: .contacts) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    private func readBirthdays() throws -> [ContactBirthday] {
        let keys: [CNKeyDescriptor] = [
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactBirthdayKey as CNKeyDescriptor,
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        var deduplicated = [String: ContactBirthday]()
        try contactStore.enumerateContacts(with: request) { contact, _ in
            guard let birthday = contact.birthday,
                  let month = birthday.month, let day = birthday.day else { return }
            let name = PersonNameComponentsFormatter.localizedString(
                from: PersonNameComponents(givenName: contact.givenName, familyName: contact.familyName),
                style: .default
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            let item = ContactBirthday(contactIdentifier: contact.identifier, name: name, month: month, day: day, year: birthday.year)
            deduplicated[item.id] = item
        }
        return Array(deduplicated.values)
    }
}
