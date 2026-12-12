import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
}

let now = Date(timeIntervalSince1970: 1_800_000_000)
let firstOccurrence = DesktopWidgetRow.occurrence(created: now, due: now)
check(firstOccurrence != DesktopWidgetRow.occurrence(created: now, due: now.addingTimeInterval(86400)),
      "A stale check must not complete the next occurrence")
check(firstOccurrence != DesktopWidgetRow.occurrence(created: now, due: nil),
      "Removing a due date invalidates the old control")
check(firstOccurrence == DesktopWidgetRow.occurrence(created: now.addingTimeInterval(0.000001), due: now),
      "Sub-millisecond storage roundoff should not disable a check")
let background = DesktopWidgetBackground(colors: [0xFF7AC6FC, 0xFF65B6F2, 0xFF4E9FE7])
let selectedID = "w:countdown:__imported__:e:中文/& ?#🙂"
let card = DesktopWidgetCard(id: selectedID, kind: .countdown, title: "Trip", symbol: "clock",
                             background: background, states: [DesktopWidgetState(date: now, value: "5", dateText: "12月31日 20:00", isRepeating: true)])
let snapshot = DesktopWidgetSnapshot(generatedAt: now, validUntil: now.addingTimeInterval(86_400),
                                     timeZoneIdentifier: "America/New_York", localeIdentifier: "zh-Hans", cards: [card])

for kind in DesktopWidgetKind.allCases {
    let id = kind.takesSelection ? kind.cardID("__imported__:e:中文/& ?#🙂") : kind.singletonID
    let route = DesktopWidgetRoute(kind: kind, cardID: id)
    check(route.url.flatMap(DesktopWidgetRoute.init(url:)) == route, "URL must preserve full id: \(kind)")
}
for raw in ["https://countdown?id=x", "todo-widget://countdown", "todo-widget://countdown?id=w:timer:x",
            "todo-widget://agenda?id=w:course", "todo-widget://agenda?unknown=x",
            "todo-widget://agenda?id=w:agenda&id=w:agenda", "todo-widget://agenda/path",
            "todo-widget://user@agenda", "todo-widget://agenda#fragment"] {
    check(URL(string: raw).flatMap(DesktopWidgetRoute.init(url:)) == nil, "Reject malformed route: \(raw)")
}
check(snapshot.card(kind: .countdown, selectedID: "deleted") == nil, "Do not substitute a deleted selection")
check(snapshot.card(kind: .timerShortcut, selectedID: selectedID) == nil, "Do not cross kinds")
check(snapshot.card(kind: .countdown, selectedID: selectedID) == card, "Resolve exact selection")

var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(identifier: "America/New_York")!
for date in [cal.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 10))!,
             cal.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 10))!] {
    let dates = DesktopWidgetSchedule.projectionDates(now: date, calendar: cal)
    let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: date))!
    check(dates.contains(tomorrow), "Include local midnight across DST")
    check(dates.first == date && Set(dates).count == dates.count, "Sorted unique projections")
}
var dense = card
dense.states = (0..<300).map { DesktopWidgetState(date: now.addingTimeInterval(Double($0) * 300)) }
let timeline = DesktopWidgetSchedule.timelineDates(card: dense, now: now, validUntil: snapshot.validUntil)
check(timeline.count <= 120, "Bound WidgetKit timeline size")
check(timeline.first == now && timeline.last == snapshot.validUntil, "Always include expiry even when timeline is capped")
check(Set(timeline).count == timeline.count, "No duplicate entries")
let reload = DesktopWidgetSchedule.reloadDate(card: dense, now: now, validUntil: snapshot.validUntil)
check(reload < snapshot.validUntil && timeline.contains(reload), "Capped timelines reload at their last state")
check(DesktopWidgetSchedule.reloadDate(card: card, now: now, validUntil: snapshot.validUntil) == snapshot.validUntil, "Short timelines reload at expiry")

let testDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("TodoDesktopWidgets-\(UUID().uuidString)", isDirectory: true)
defer { try? FileManager.default.removeItem(at: testDirectory) }
let storage = DesktopWidgetStorage(directory: testDirectory)
if case .missing = storage.load() {} else { fatalError("Missing snapshot must remain missing") }
let firstChange = try storage.save(snapshot)
check(firstChange == Set(DesktopWidgetKind.allCases), "First export redraws every kind")
if case .ready(let decoded) = storage.load() { check(decoded == snapshot, "Round-trip the shared snapshot") }
else { fatalError("Read a valid atomically written snapshot") }
if case .ready(let index) = storage.loadIndex() {
    check(index.entry(kind: .countdown, selectedID: selectedID)?.title == "Trip", "Index lists selectable items")
    check(index.entry(kind: .countdown, selectedID: "deleted") == nil, "Index never substitutes a deleted item")
} else { fatalError("Index must load") }

// Re-exporting the same content later must not request reloads.
var later = snapshot
later.generatedAt = now.addingTimeInterval(60)
later.cards[0].states[0].date = now.addingTimeInterval(60)
let unchanged = try storage.save(later)
check(unchanged.isEmpty, "Unchanged content does not reload widgets")
var edited = later
edited.cards[0].states[0].value = "4"
let editedChange = try storage.save(edited)
check(editedChange == [.countdown], "Only the edited kind reloads")

check(storage.coverURL("../../secret") == nil && storage.coverURL("..\\secret") == nil, "Reject cover traversal")
check(storage.coverURL("sample.jpg")?.lastPathComponent == "sample.jpg", "Resolve safe cover filename")

var duplicate = snapshot
duplicate.cards.append(card)
try storage.save(duplicate)
if case .ready(let decoded) = storage.load() { check(decoded.cards.count == 1, "Duplicate ids are collapsed, not fatal") }

var invalid = snapshot
invalid.cards[0].states = []
do { try storage.save(invalid); fatalError("Reject cards without states") }
catch DesktopWidgetStorageError.invalidSnapshot {}
if case .ready = storage.load() {} else { fatalError("Invalid write must preserve prior export") }

let indexURL = testDirectory.appendingPathComponent(DesktopWidgetStorage.folder).appendingPathComponent(DesktopWidgetStorage.indexFile)
var json = try JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as! [String: Any]
json["schemaVersion"] = DesktopWidgetIndex.currentVersion + 1
try JSONSerialization.data(withJSONObject: json).write(to: indexURL, options: .atomic)
if case .incompatible = storage.loadIndex() {} else { fatalError("Unknown schema must not be rendered") }
try Data("broken".utf8).write(to: indexURL, options: .atomic)
if case .corrupt = storage.loadIndex() {} else { fatalError("Handle corrupt storage without crashing") }
if case .unavailable = DesktopWidgetStorage(directory: nil).load() {} else { fatalError("Missing App Group must stay unavailable") }
print("Desktop widget contract checks passed")
