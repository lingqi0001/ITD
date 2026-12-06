// Run: swiftc TodoReminders/Features/AppleIntegration/AppleAccess.swift Tests/AppleAccess/main.swift -o apple-access-tests

// First launch: deny Reminders, allow Calendar; repeated refreshes must retain
// both decisions even while the system status is still undetermined.
let reminders = AppleAccess.notDetermined.resolving(requestGranted: false)
let calendar = AppleAccess.notDetermined.resolving(requestGranted: true)
precondition(reminders == .denied)
precondition(calendar == .full)
for _ in 0..<5 {
    precondition(AppleAccess.notDetermined.resolving(requestGranted: false) == reminders)
    precondition(AppleAccess.notDetermined.resolving(requestGranted: true) == calendar)
    precondition(AppleAccess.recovery(reminders: reminders, calendar: calendar) == .remindersSettings)
}

// The opposite partial grant behaves independently too.
precondition(AppleAccess.recovery(reminders: .full, calendar: .denied) == .calendarSettings)
precondition(AppleAccess.recovery(reminders: .denied, calendar: .notDetermined) == .remindersSettings)
precondition(AppleAccess.recovery(reminders: .notDetermined, calendar: .denied) == .calendarSettings)

// A fresh granted callback survives a stale system value. Backgrounding for
// Settings expires that callback; revocation must then take effect immediately.
precondition(AppleAccess.full.resolving(requestGranted: false) == .full)
precondition(AppleAccess.denied.resolving(requestGranted: true) == .full)
precondition(AppleAccess.writeOnly.resolving(requestGranted: true) == .full)
precondition(AppleAccess.denied.resolving(requestGranted: nil) == .denied)
precondition(AppleAccess.restricted.resolving(requestGranted: true) == .restricted)
precondition(AppleAccess.writeOnly.resolving(requestGranted: nil) == .writeOnly)
precondition(AppleAccess.recovery(reminders: .full, calendar: .full) == .none)
precondition(AppleAccess.recovery(reminders: nil, calendar: .writeOnly) == .calendarSettings)

// Unselected sources do not block finishing. Restrictions cannot be fixed by
// repeatedly prompting, and an unanswered/failed request remains retryable.
precondition(AppleAccess.recovery(reminders: nil, calendar: .full) == .none)
precondition(AppleAccess.recovery(reminders: .restricted, calendar: .full) == .none)
precondition(AppleAccess.recovery(reminders: .restricted, calendar: .notDetermined) == .requestAccess)
precondition(AppleAccess.notDetermined.resolving(requestGranted: nil) == .notDetermined)
precondition(AppleAccess.recovery(reminders: .notDetermined, calendar: nil) == .requestAccess)
print("Passed Apple permission and recovery regression cases.")
