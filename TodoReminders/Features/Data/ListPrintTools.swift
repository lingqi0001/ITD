import UIKit
import SwiftUI

/// Native AirPrint renderer for a reminder list, including section grouping and nested subtasks.
final class ReminderListPrintRenderer: UIPrintPageRenderer {
    private let list: ReminderList
    private let titleAttributes: [NSAttributedString.Key: Any]
    private let bodyAttributes: [NSAttributedString.Key: Any]

    init(list: ReminderList) {
        self.list = list
        titleAttributes = [.font: UIFont.boldSystemFont(ofSize: 22), .foregroundColor: UIColor.label]
        bodyAttributes = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.label]
        super.init()
        headerHeight = 34
        footerHeight = 30
    }

    override func drawHeader(for page: Int, in printableRect: CGRect) {
        let title = NSAttributedString(string: list.name, attributes: titleAttributes)
        title.draw(in: CGRect(x: printableRect.minX, y: printableRect.minY, width: printableRect.width, height: 28))
    }

    override func drawFooter(for page: Int, in printableRect: CGRect) {
        let text = NSAttributedString(string: String(localized: "Page \(page + 1)"), attributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.secondaryLabel])
        let size = text.size()
        text.draw(in: CGRect(x: printableRect.maxX - size.width, y: printableRect.minY + 8, width: size.width, height: size.height))
    }

    override func drawContent(for page: Int, in printableRect: CGRect) {
        let formatter = DateFormatter(); formatter.dateStyle = .medium; formatter.timeStyle = .short
        var y = printableRect.minY
        func line(_ text: String, bold: Bool = false, indent: CGFloat = 0, size: CGFloat = 11) {
            let attrs: [NSAttributedString.Key: Any] = bold
                ? [.font: UIFont.boldSystemFont(ofSize: size + 1), .foregroundColor: UIColor.label]
                : [.font: UIFont.systemFont(ofSize: size), .foregroundColor: UIColor.label]
            let attributed = NSAttributedString(string: text, attributes: attrs)
            let width = printableRect.width - indent
            let bounds = attributed.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            attributed.draw(in: CGRect(x: printableRect.minX + indent, y: y, width: width, height: bounds.height))
            y += bounds.height + 5
        }
        for section in [nil] + list.sections.map { Optional($0) } {
            if let section { line(section.title, bold: true, size: 13); y += 3 }
            let rows = list.sortedReminders.filter { section == nil ? ($0.sectionId == nil) : ($0.sectionId == section?.id) }
            for reminder in rows {
                let mark = reminder.completed ? "☑" : "☐"
                var detail = "\(mark) \(reminder.title)"
                if let due = reminder.effectiveDueAt { detail += reminder.timeEnabled ? " — \(formatter.string(from: due))" : " — \(formatter.string(from: due).components(separatedBy: ",").first ?? "")" }
                line(detail)
                if !reminder.notes.isEmpty { line(reminder.notes, indent: 18, size: 10) }
                for subtask in reminder.subtasks { line("\(subtask.completed ? "☑" : "☐") \(subtask.title)", indent: 18, size: 10) }
            }
            y += 7
        }
    }

    func pdfData() throws -> Data {
        let paper = UIPrintPaper(bestFitFor: list.reminders.isEmpty ? [CGRect(x: 0, y: 0, width: 560, height: 400)] : [CGRect(x: 0, y: 0, width: 560, height: 780)], withPages: 1)
        setPrintableRect(paper.printableRect, forPageAt: 0)
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output) else { throw BackupError("Could not create PDF") }
        var mediaBox = paper.paperSize
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { throw BackupError("Could not create PDF context") }
        prepare(forPrintingJob: 1)
        let pages = numberOfPages
        guard pages > 0 else { throw BackupError("Nothing to print") }
        for page in 0..<pages {
            var box = paper.paperSize
            context.beginPage(mediaBox: &box)
            if page == 0 { drawHeader(for: page, in: printableRect) }
            drawContent(for: page, in: printableRect)
            drawFooter(for: page, in: printableRect)
            context.endPage()
        }
        context.closePDF()
        return output as Data
    }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ListPrintTools {
    static func print(_ list: ReminderList, from presenter: UIViewController) {
        let renderer = ReminderListPrintRenderer(list: list)
        renderer.prepare(forPrintingJob: 1)
        UIPrintInteractionController.shared.printFormatter = renderer
        UIPrintInteractionController.shared.present(from: presenter.view, animated: true) { _, _, _, error in
            if let error { print("Print failed: \(error)") }
        }
    }
}
