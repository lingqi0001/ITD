import SwiftUI
import UIKit

@MainActor
enum CalendarTabIcon {
    private static var fallbackImages: [Int: UIImage] = [:]
    private static var symbolAvailability: [Int: Bool] = [:]

    static func image(day: Int) -> Image {
        let name = "\(day).calendar"
        let available = symbolAvailability[day] ?? (UIImage(systemName: name) != nil)
        symbolAvailability[day] = available
        if available {
            return Image(systemName: name)
        }
        if let cached = fallbackImages[day] {
            return Image(uiImage: cached)
        }

        // A monochrome template lets both the native and custom bars apply their own tint.
        let size = CGSize(width: 22, height: 22)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let body = CGRect(x: 1.75, y: 3.25, width: 18.5, height: 17)
            let outline = UIBezierPath(roundedRect: body, cornerRadius: 3.25)
            outline.lineWidth = 1.5
            UIColor.black.setStroke()
            outline.stroke()

            let ink = context.cgContext
            ink.setLineWidth(1.5)
            ink.setLineCap(.round)
            let bindingCenters: [CGFloat] = [6.5, 15.5]
            for x in bindingCenters {
                ink.move(to: CGPoint(x: x, y: 1.5))
                ink.addLine(to: CGPoint(x: x, y: 5.1))
            }
            ink.move(to: CGPoint(x: body.minX, y: 7.6))
            ink.addLine(to: CGPoint(x: body.maxX, y: 7.6))
            ink.strokePath()

            let number = NSAttributedString(string: String(day), attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: UIColor.black,
            ])
            let numberSize = number.size()
            number.draw(at: CGPoint(x: (size.width - numberSize.width) / 2,
                                    y: 13.8 - numberSize.height / 2))
        }.withRenderingMode(.alwaysTemplate)
        fallbackImages[day] = image
        return Image(uiImage: image)
    }
}

/// Publishes when the local calendar day changes so the tab icon updates at midnight.
@MainActor
final class TodayClock: ObservableObject {
    static let shared = TodayClock()
    @Published private(set) var day = Calendar.current.component(.day, from: Date())
    private var observers: [NSObjectProtocol] = []

    private init() {
        let names: [Notification.Name] = [
            .NSCalendarDayChanged,
            UIApplication.significantTimeChangeNotification,
            UIApplication.didBecomeActiveNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { TodayClock.shared.refresh() }
            }
        }
    }

    private func refresh() {
        let now = Calendar.current.component(.day, from: Date())
        if now != day { day = now }
    }
}
