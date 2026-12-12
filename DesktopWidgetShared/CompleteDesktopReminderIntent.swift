import AppIntents

// Run in the app process, including on a background launch, so the live store
// remains the sole writer of reminders and their scheduled notifications.
struct CompleteDesktopReminderIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Complete Reminder"
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = false
    @MainActor static var complete: ((String, String) async -> Void)?

    @Parameter(title: "Reminder") var reminderID: String
    @Parameter(title: "Occurrence") var occurrence: String

    init() {}
    init(id: String, token: String) {
        reminderID = id
        occurrence = token
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await Self.complete?(reminderID, occurrence)
        return .result()
    }
}
