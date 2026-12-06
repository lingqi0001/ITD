/// Shared permission policy for Calendar and Reminders. A completed request is
/// authoritative until EventKit confirms it or the app enters the background.
enum AppleAccess: Equatable {
    case notDetermined, denied, restricted, writeOnly, full

    func resolving(requestGranted: Bool?) -> Self {
        if self == .restricted { return .restricted }
        if requestGranted == true { return .full }
        guard self == .notDetermined, let requestGranted else { return self }
        return requestGranted ? .full : .denied
    }

    var requiresSettings: Bool { self == .denied || self == .writeOnly }

    enum Recovery: Equatable { case none, requestAccess, remindersSettings, calendarSettings }

    /// Resolve blocked sources first, so an undetermined source cannot swallow
    /// the tap intended to open Settings for an already denied source.
    static func recovery(reminders: Self?, calendar: Self?) -> Recovery {
        if reminders?.requiresSettings == true { return .remindersSettings }
        if calendar?.requiresSettings == true { return .calendarSettings }
        if reminders == .notDetermined || calendar == .notDetermined { return .requestAccess }
        return .none
    }
}
