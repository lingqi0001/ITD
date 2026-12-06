import UIKit
import SwiftUI

/// AirPrint for a reminder list (Android TodoPrintHelper): title, sections, reminders with
/// due dates, notes and nested subtasks. HTML markup lets UIKit paginate the output.
enum ListPrintTools {
    static func html(for list: ReminderList) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        var body = "<h1 style=\"color:\(cssColor(list.colorArgb))\">\(escape(list.name))</h1>"
        let sections: [ListSection?] = [nil] + list.sections.map { Optional($0) }
        for section in sections {
            let rows = list.sortedReminders.filter { r in
                guard list.showCompleted || !r.completed else { return false }
                return section == nil
                    ? (r.sectionId == nil || !list.sections.contains { $0.id == r.sectionId })
                    : r.sectionId == section?.id
            }
            if rows.isEmpty { continue }
            if let section { body += "<h2>\(escape(section.title))</h2>" }
            body += "<ul>"
            for reminder in rows { body += item(reminder, formatter: formatter) }
            body += "</ul>"
        }
        return """
        <html><head><meta charset="utf-8"><style>
        body { font-family: -apple-system, sans-serif; font-size: 11pt; }
        h1 { font-size: 22pt; margin: 0 0 12pt; } h2 { font-size: 13pt; margin: 14pt 0 4pt; }
        ul { list-style: none; padding-left: 0; margin: 0; } ul ul { padding-left: 18pt; }
        li { margin: 4pt 0; } .meta { color: #666; font-size: 9.5pt; } .done { color: #888; text-decoration: line-through; }
        </style></head><body>\(body)</body></html>
        """
    }

    private static func item(_ reminder: Reminder, formatter: DateFormatter) -> String {
        formatter.timeStyle = reminder.timeEnabled ? .short : .none
        var html = "<li><span class=\"\(reminder.completed ? "done" : "")\">\(reminder.completed ? "☑" : "☐") \(escape(reminder.title))</span>"
        if reminder.flagged { html += " ⚑" }
        if let due = reminder.effectiveDueAt { html += "<div class=\"meta\">\(escape(formatter.string(from: due)))</div>" }
        if !reminder.notes.isEmpty { html += "<div class=\"meta\">\(escape(reminder.notes))</div>" }
        if !reminder.subtasks.isEmpty {
            html += "<ul>"
            for subtask in reminder.subtasks {
                html += "<li class=\"\(subtask.completed ? "done" : "")\">\(subtask.completed ? "☑" : "☐") \(escape(subtask.title))</li>"
            }
            html += "</ul>"
        }
        return html + "</li>"
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: "<br>")
    }

    private static func cssColor(_ argb: UInt32) -> String {
        String(format: "#%06X", argb & 0xFFFFFF)
    }

    @MainActor
    static func print(_ list: ReminderList) {
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = list.name
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printFormatter = UIMarkupTextPrintFormatter(markupText: html(for: list))
        controller.present(animated: true, completionHandler: nil)
    }

    /// Plain-text AirPrint used by the Eisenhower Matrix (Android printUserLists).
    @MainActor
    static func printText(_ text: String, title: String) {
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = title
        let formatter = UISimpleTextPrintFormatter(text: text)
        formatter.font = UIFont.systemFont(ofSize: 11)
        formatter.perPageContentInsets = UIEdgeInsets(top: 36, left: 36, bottom: 36, right: 36)
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printFormatter = formatter
        controller.present(animated: true, completionHandler: nil)
    }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension View {
    /// The system share panel. iPhone / iPad show it in a sheet; a Mac cannot host the share panel
    /// inside a SwiftUI sheet (it comes up empty), so there it opens as the share popover next to
    /// this view. `items` is read when the panel opens.
    func activityShare(isPresented: Binding<Bool>, items: @escaping () -> [Any]) -> some View {
        modifier(ActivityShareModifier(isPresented: isPresented, items: items))
    }
}

private struct ActivityShareModifier: ViewModifier {
    @Binding var isPresented: Bool
    let items: () -> [Any]

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content.background(ActivityPopoverAnchor(isPresented: $isPresented, items: items))
        #else
        content.sheet(isPresented: $isPresented) { ActivitySheet(items: items()).appStores() }
        #endif
    }
}

#if targetEnvironment(macCatalyst)
/// Invisible anchor that presents `UIActivityViewController` as a popover from its own frame.
private struct ActivityPopoverAnchor: UIViewRepresentable {
    @Binding var isPresented: Bool
    let items: () -> [Any]

    final class Coordinator {
        weak var controller: UIActivityViewController?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard isPresented, context.coordinator.controller == nil else { return }
        let coordinator = context.coordinator
        let binding = $isPresented
        let shared = items()
        DispatchQueue.main.async {
            guard coordinator.controller == nil, var host = view.window?.rootViewController else {
                binding.wrappedValue = false
                return
            }
            while let next = host.presentedViewController, !next.isBeingDismissed { host = next }
            let controller = UIActivityViewController(activityItems: shared, applicationActivities: nil)
            controller.popoverPresentationController?.sourceView = view
            controller.popoverPresentationController?.sourceRect = view.bounds
            // Called when sharing finishes and when the popover is dismissed without sharing.
            controller.completionWithItemsHandler = { _, _, _, _ in
                coordinator.controller = nil
                binding.wrappedValue = false
            }
            coordinator.controller = controller
            host.present(controller, animated: true)
        }
    }
}
#endif
