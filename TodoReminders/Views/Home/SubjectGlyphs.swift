import SwiftUI

// Subject icons (courses first, other icon pickers at the end). Each glyph is line art on a 24-unit grid,
// written as SVG-style shapes and drawn with the foreground style. Icon names use the "subject." prefix so
// they can sit next to SF Symbol names in `icon` fields; places that can only show an SF Symbol use `sfFallback`.

struct SubjectIcon: Identifiable {
    let id: String
    let zh: String
    let en: String
    /// Lowercased substrings of a course name that pick this icon.
    let keywords: [String]
    /// Whole-name matches (short Latin words such as "pe" / "ai").
    var exact: [String] = []
    let sfFallback: String
    /// Stroked shapes, then filled dots.
    let strokes: [String]
    var fills: [String] = []

    var name: String { "subject.\(id)" }
    var title: String { Locale.current.language.languageCode?.identifier == "zh" ? zh : en }

    /// Order shown in pickers.
    static let all: [SubjectIcon] = [
        SubjectIcon(id: "calculus", zh: "高数", en: "Calculus",
                    keywords: ["高数", "高等数学", "微积分", "数学", "数分", "calculus", "math"],
                    sfFallback: "function", strokes: ["M17 5H7l6 7-6 7h10"]),
        SubjectIcon(id: "linear", zh: "线性代数", en: "Linear Algebra",
                    keywords: ["线代", "线性代数", "代数", "矩阵", "algebra", "linear", "matri"],
                    sfFallback: "square.grid.2x2", strokes: ["R4 4 16 16 4", "M12 4v16M4 12h16"]),
        SubjectIcon(id: "probability", zh: "概率论", en: "Probability",
                    keywords: ["概率", "随机", "probab"],
                    sfFallback: "dice", strokes: ["R4 4 16 16 4"], fills: ["C9 9 1.5", "C15 15 1.5"]),
        SubjectIcon(id: "statistics", zh: "统计学", en: "Statistics",
                    keywords: ["统计", "statist"],
                    sfFallback: "chart.bar", strokes: ["M6 20v-6M12 20V5M18 20v-9"]),
        SubjectIcon(id: "physics", zh: "物理", en: "Physics",
                    keywords: ["物理", "力学", "光学", "电磁", "热学", "physic"],
                    sfFallback: "atom", strokes: ["E12 12 9.5 4.2 45", "E12 12 9.5 4.2 -45"]),
        SubjectIcon(id: "chemistry", zh: "化学", en: "Chemistry",
                    keywords: ["化学", "化工", "chem"],
                    sfFallback: "flask", strokes: ["M9 3h6M10 3v6l-5 9a2 2 0 0 0 1.8 3h10.4a2 2 0 0 0 1.8-3l-5-9V3"]),
        SubjectIcon(id: "biology", zh: "生物", en: "Biology",
                    keywords: ["生物", "生命", "植物", "生态", "biolog", "ecolog"],
                    sfFallback: "leaf", strokes: ["M5 19C5 11 11 5 19 5c0 8-6 14-14 14zM5 19l7-7"]),
        SubjectIcon(id: "astronomy", zh: "天文", en: "Astronomy",
                    keywords: ["天文", "宇宙", "astro"],
                    sfFallback: "moon", strokes: ["M20 14.5A8 8 0 1 1 9.5 4 6.5 6.5 0 0 0 20 14.5z"]),
        SubjectIcon(id: "geography", zh: "地理", en: "Geography",
                    keywords: ["地理", "地球", "geog"],
                    sfFallback: "globe", strokes: ["E12 12 9 9 0", "E12 12 4 9 0"]),
        SubjectIcon(id: "history", zh: "历史", en: "History",
                    keywords: ["历史", "史", "histor"],
                    sfFallback: "clock", strokes: ["E12 12 9 9 0", "M12 7v5l3 2"]),
        SubjectIcon(id: "english", zh: "英语", en: "English",
                    keywords: ["英语", "英文", "外语", "日语", "法语", "德语", "韩语", "俄语", "翻译", "english", "japanese", "french", "german", "spanish", "language"],
                    sfFallback: "character.book.closed",
                    strokes: ["M3.5 5h8M7.5 3v2M5 5c.6 3 2.6 5.4 5.6 6.8M10 5c-.6 3-2.6 5.4-5.6 6.8", "M13 21l4-10 4 10M14.4 17.6h5.2"]),
        SubjectIcon(id: "chinese", zh: "语文", en: "Literature",
                    keywords: ["语文", "文学", "写作", "中文", "汉语", "古文", "诗", "literat", "writing", "chinese", "poetry"],
                    sfFallback: "pencil", strokes: ["M4 20l1-4L16 5l3 3L8 19z"]),
        SubjectIcon(id: "speaking", zh: "口语", en: "Speaking",
                    keywords: ["口语", "演讲", "听力", "沟通", "交流", "辩论", "speak", "speech", "debate"],
                    sfFallback: "bubble.left",
                    strokes: ["M5 5h14a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-8l-5 4v-4H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2z"]),
        SubjectIcon(id: "programming", zh: "编程", en: "Coding",
                    keywords: ["编程", "程序", "代码", "软件", "算法", "数据结构", "计算机", "java", "python", "c++", "c语言", "coding", "program", "code", "software", "algorithm", "computer"],
                    sfFallback: "chevron.left.forwardslash.chevron.right", strokes: ["M8 7l-5 5 5 5M16 7l5 5-5 5M14 5l-4 14"]),
        SubjectIcon(id: "ai", zh: "人工智能", en: "AI",
                    keywords: ["人工智能", "智能", "机器学习", "深度学习", "神经网络", "artificial", "machine learning", "deep learning"],
                    exact: ["ai"],
                    sfFallback: "sparkle", strokes: ["M12 3c.5 4.5 4.5 8.5 9 9-4.5.5-8.5 4.5-9 9-.5-4.5-4.5-8.5-9-9 4.5-.5 8.5-4.5 9-9z"]),
        SubjectIcon(id: "database", zh: "数据库", en: "Database",
                    keywords: ["数据库", "数据", "大数据", "database", "sql", "data"],
                    sfFallback: "cylinder", strokes: ["E12 6 7 3 0", "M5 6v12c0 1.7 3.1 3 7 3s7-1.3 7-3V6"]),
        SubjectIcon(id: "circuit", zh: "电路", en: "Circuits",
                    keywords: ["电路", "电子", "电工", "电气", "模电", "数电", "circuit", "electr"],
                    sfFallback: "bolt", strokes: ["M13 3L5 13.5h6L10 21l8-10.5h-6z"]),
        SubjectIcon(id: "mechanics", zh: "机械", en: "Engineering",
                    keywords: ["机械", "工程", "制图", "机电", "材料", "mechan", "engineer"],
                    sfFallback: "wrench.adjustable",
                    strokes: ["M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.8-3.8a6 6 0 0 1-7.9 7.9l-6.9 6.9a2.1 2.1 0 0 1-3-3l6.9-6.9a6 6 0 0 1 7.9-7.9z"]),
        SubjectIcon(id: "architecture", zh: "建筑", en: "Architecture",
                    keywords: ["建筑", "土木", "城市", "规划", "archit", "civil"],
                    sfFallback: "house", strokes: ["M4 10l8-6 8 6v10H4zM10 20v-5h4v5"]),
        SubjectIcon(id: "design", zh: "设计", en: "Design",
                    keywords: ["设计", "design"], exact: ["ui", "ux"],
                    sfFallback: "pencil.tip", strokes: ["M5 19l2-8 7-7 6 6-7 7zM5 19l5.5-5.5", "E12 12 1.5 1.5 0"]),
        SubjectIcon(id: "art", zh: "美术", en: "Art",
                    keywords: ["美术", "绘画", "艺术", "素描", "书法", "painting", "drawing", "sketch"],
                    exact: ["art", "arts", "fine arts"],
                    sfFallback: "paintpalette",
                    strokes: ["M12 3a9 9 0 1 0 0 18c1.2 0 1.8-.9 1.8-1.8 0-1.1-1-1.5-1-2.4 0-1 .8-1.8 1.8-1.8H17a4 4 0 0 0 4-4c0-4.4-4-8-9-8z"],
                    fills: ["C8 11 1.3", "C12 7.5 1.3"]),
        SubjectIcon(id: "photography", zh: "摄影", en: "Photography",
                    keywords: ["摄影", "影视", "拍摄", "电影", "photo", "film", "cinema"],
                    sfFallback: "camera", strokes: ["R3 6 18 14 3", "E12 13 3.5 3.5 0"]),
        SubjectIcon(id: "music", zh: "音乐", en: "Music",
                    keywords: ["音乐", "声乐", "钢琴", "乐理", "合唱", "music", "piano", "choir"],
                    sfFallback: "music.note", strokes: ["M10 18V4l8 3", "E7.5 18 2.5 2.5 0"]),
        SubjectIcon(id: "pe", zh: "体育", en: "PE",
                    keywords: ["体育", "运动", "篮球", "足球", "排球", "羽毛球", "网球", "乒乓", "健身", "游泳", "跑步", "瑜伽", "sport", "gym", "fitness", "basketball", "football", "soccer", "tennis", "yoga"],
                    exact: ["pe"],
                    sfFallback: "volleyball", strokes: ["E12 12 9 9 0", "M12 3c-3 4-3 10 0 18M3.5 9c5 1 12 1 17 0"]),
        SubjectIcon(id: "psychology", zh: "心理", en: "Psychology",
                    keywords: ["心理", "psych"],
                    sfFallback: "brain",
                    strokes: ["M12 5a3 3 0 0 0-5.9-.6A3 3 0 0 0 4 9a3 3 0 0 0 0 6 3 3 0 0 0 2.5 4.5A3 3 0 0 0 12 19z",
                              "M12 5a3 3 0 0 1 5.9-.6A3 3 0 0 1 20 9a3 3 0 0 1 0 6 3 3 0 0 1-2.5 4.5A3 3 0 0 1 12 19z", "M12 5v14"]),
        SubjectIcon(id: "philosophy", zh: "哲学", en: "Philosophy",
                    keywords: ["哲学", "思想", "思政", "马克思", "毛概", "伦理", "逻辑", "政治", "philos", "logic", "ethic", "politic"],
                    sfFallback: "lightbulb",
                    strokes: ["M10 21h4", "M12 3a6 6 0 0 0-3.5 10.9c.6.5 1 1.2 1 2V17h5v-1.1c0-.8.4-1.5 1-2A6 6 0 0 0 12 3z"]),
        SubjectIcon(id: "economics", zh: "经济", en: "Economics",
                    keywords: ["经济", "金融", "商业", "市场", "营销", "管理", "投资", "econ", "business", "market", "financ", "manage"],
                    sfFallback: "chart.line.uptrend.xyaxis", strokes: ["M3 17l6-6 4 4 8-8M15 7h6v6"]),
        SubjectIcon(id: "accounting", zh: "会计", en: "Accounting",
                    keywords: ["会计", "财务", "审计", "税", "account", "audit", "taxation"],
                    exact: ["tax"],
                    sfFallback: "yensign.circle", strokes: ["E12 12 9 9 0", "M9 7.5l3 4 3-4M12 11.5V17M9.5 13h5"]),
        SubjectIcon(id: "law", zh: "法律", en: "Law",
                    keywords: ["法律", "法学", "宪法", "民法", "刑法", "法理", "法规", "legal", "law"],
                    sfFallback: "scalemass",
                    strokes: ["M12 4v16M8 20h8M5 7h14", "M5 7l-2.5 6a2.5 2.5 0 0 0 5 0zM19 7l-2.5 6a2.5 2.5 0 0 0 5 0z"]),
        SubjectIcon(id: "medicine", zh: "医学", en: "Medicine",
                    keywords: ["医学", "医", "护理", "药", "解剖", "病理", "临床", "medic", "nurs", "anatom", "pharma"],
                    sfFallback: "cross", strokes: ["M12 5v14M5 12h14"]),
    ]

    /// Picker names, in order.
    static let names: [String] = all.map(\.name)

    private static let byName: [String: SubjectIcon] = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    /// Name-matching order: specific subjects before the broad ones they overlap with
    /// (人工智能 before 编程, 数据结构 before 数据库, 概率论与数理统计 before 统计, 英语写作 before 写作…).
    private static let matchOrder = ["ai", "programming", "database", "probability", "statistics", "linear", "calculus",
                                     "english", "speaking", "physics", "circuit", "chemistry", "biology", "astronomy",
                                     "geography", "psychology", "philosophy", "law", "accounting", "economics", "design",
                                     "architecture", "photography", "music", "art", "pe", "medicine", "mechanics",
                                     "history", "chinese"]

    static func named(_ name: String) -> SubjectIcon? { byName[name] }
    static func isSubject(_ name: String) -> Bool { byName[name] != nil }

    /// SF Symbol to use where only SF Symbols can be drawn (menus, pixel skin, widgets).
    static func sfSymbol(_ name: String) -> String { byName[name]?.sfFallback ?? name }

    /// Icon picked from a course name, or nil when nothing matches.
    static func match(courseName: String) -> SubjectIcon? {
        let key = courseName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        for id in matchOrder {
            guard let icon = byName["subject.\(id)"] else { continue }
            if icon.exact.contains(key) || icon.keywords.contains(where: { key.contains($0) }) { return icon }
        }
        return nil
    }

    // MARK: Geometry

    fileprivate var paths: (stroke: Path, fill: Path) {
        var stroke = Path(), fill = Path()
        for spec in strokes { SubjectShape.add(spec, to: &stroke) }
        for spec in fills { SubjectShape.add(spec, to: &fill) }
        return (stroke, fill)
    }
}

/// Draws a subject icon in the foreground style, scaled to fit the frame.
struct SubjectGlyph: View {
    let icon: SubjectIcon
    /// Line width on the 24-unit grid.
    var lineWidth: CGFloat = 2

    var body: some View {
        let paths = icon.paths
        let lineWidth = self.lineWidth
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 24
            let t = CGAffineTransform(translationX: (size.width - 24 * s) / 2, y: (size.height - 24 * s) / 2).scaledBy(x: s, y: s)
            ctx.stroke(paths.stroke.applying(t), with: .foreground,
                       style: StrokeStyle(lineWidth: lineWidth * s, lineCap: .round, lineJoin: .round))
            ctx.fill(paths.fill.applying(t), with: .foreground)
        }
        .accessibilityHidden(true)
    }
}

/// Any icon name: subject icons draw as glyphs, everything else as an SF Symbol.
/// With `size`, SF Symbols use that font size and glyphs a matching box; without it both fill the frame.
struct AppSymbol: View {
    let name: String
    var size: CGFloat? = nil
    var weight: Font.Weight = .semibold

    init(_ name: String, size: CGFloat? = nil, weight: Font.Weight = .semibold) {
        self.name = name
        self.size = size
        self.weight = weight
    }

    var body: some View {
        if let icon = SubjectIcon.named(name) {
            let box = size.map { $0 * 1.15 }
            SubjectGlyph(icon: icon, lineWidth: weight == .regular ? 1.7 : 2)
                .frame(width: box, height: box)
        } else if let size {
            Image(systemName: name).font(.system(size: size, weight: weight))
        } else {
            Image(systemName: name).resizable().scaledToFit()
        }
    }
}

/// Course badge: rounded square in the course colour with the icon in dark or white ink.
struct CourseIconTile: View {
    let color: Color
    let icon: String
    var size: CGFloat = 32

    var body: some View {
        let ink: Color = HomeCardPalette.luma(of: color) > 0.72 ? HomeCardPalette.darkInk : .white
        AppSymbol(icon, size: size * 0.44)
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).pixelFill(color))
            .accessibilityHidden(true)
    }
}

// MARK: - Shape specs

/// Parses one shape spec on the 24 grid:
/// `E cx cy rx ry rotationDeg` ellipse, `C cx cy r` circle, `R x y w h radius` rounded rect,
/// anything else is SVG path data (M L H V C S A Z, absolute and relative).
private enum SubjectShape {
    static func add(_ spec: String, to path: inout Path) {
        guard let head = spec.first else { return }
        let rest = String(spec.dropFirst())
        switch head {
        case "E":
            let n = numbers(rest)
            guard n.count >= 5 else { return }
            let ellipse = Path(ellipseIn: CGRect(x: n[0] - n[2], y: n[1] - n[3], width: n[2] * 2, height: n[3] * 2))
            let t = CGAffineTransform(translationX: n[0], y: n[1])
                .rotated(by: n[4] * .pi / 180)
                .translatedBy(x: -n[0], y: -n[1])
            path.addPath(ellipse, transform: t)
        case "C":
            let n = numbers(rest)
            guard n.count >= 3 else { return }
            path.addEllipse(in: CGRect(x: n[0] - n[2], y: n[1] - n[2], width: n[2] * 2, height: n[2] * 2))
        case "R":
            let n = numbers(rest)
            guard n.count >= 5 else { return }
            path.addRoundedRect(in: CGRect(x: n[0], y: n[1], width: n[2], height: n[3]),
                                cornerSize: CGSize(width: n[4], height: n[4]))
        default:
            addSVG(spec, to: &path)
        }
    }

    static func numbers(_ text: String) -> [CGFloat] {
        var scanner = PathScanner(text)
        var out: [CGFloat] = []
        while let n = scanner.number() { out.append(n) }
        return out
    }

    /// Minimal SVG path-data reader.
    struct PathScanner {
        let chars: [Character]
        var i = 0
        init(_ text: String) { chars = Array(text) }

        mutating func skipSeparators() {
            while i < chars.count, chars[i] == " " || chars[i] == "," || chars[i] == "\n" { i += 1 }
        }

        mutating func command() -> Character? {
            skipSeparators()
            guard i < chars.count, chars[i].isLetter else { return nil }
            defer { i += 1 }
            return chars[i]
        }

        var atNumber: Bool {
            var j = i
            while j < chars.count, chars[j] == " " || chars[j] == "," { j += 1 }
            guard j < chars.count else { return false }
            let c = chars[j]
            return c.isNumber || c == "-" || c == "+" || c == "."
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            guard atNumber else { return nil }
            var s = ""
            if chars[i] == "-" || chars[i] == "+" { s.append(chars[i]); i += 1 }
            var seenDot = false
            while i < chars.count {
                let c = chars[i]
                if c.isNumber { s.append(c) }
                else if c == "." && !seenDot { seenDot = true; s.append(c) }
                else { break }
                i += 1
            }
            return Double(s).map { CGFloat($0) }
        }

        /// Arc flags may be written without separators ("a1 1 0 01 2 2").
        mutating func flag() -> Bool? {
            skipSeparators()
            guard i < chars.count, chars[i] == "0" || chars[i] == "1" else { return nil }
            defer { i += 1 }
            return chars[i] == "1"
        }
    }

    static func addSVG(_ d: String, to path: inout Path) {
        var sc = PathScanner(d)
        var current = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint? = nil
        var cmd: Character = "M"
        while true {
            if let c = sc.command() { cmd = c } else if !sc.atNumber { break }
            let rel = cmd.isLowercase
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { rel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y) }
            switch cmd {
            case "M", "m":
                guard let x = sc.number(), let y = sc.number() else { return }
                current = pt(x, y); start = current
                path.move(to: current)
                cmd = rel ? "l" : "L"   // following pairs are line-tos
                lastControl = nil
            case "L", "l":
                guard let x = sc.number(), let y = sc.number() else { return }
                current = pt(x, y); path.addLine(to: current); lastControl = nil
            case "H", "h":
                guard let x = sc.number() else { return }
                current = CGPoint(x: rel ? current.x + x : x, y: current.y); path.addLine(to: current); lastControl = nil
            case "V", "v":
                guard let y = sc.number() else { return }
                current = CGPoint(x: current.x, y: rel ? current.y + y : y); path.addLine(to: current); lastControl = nil
            case "C", "c":
                guard let x1 = sc.number(), let y1 = sc.number(), let x2 = sc.number(), let y2 = sc.number(),
                      let x = sc.number(), let y = sc.number() else { return }
                let c1 = pt(x1, y1), c2 = pt(x2, y2), end = pt(x, y)
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2; current = end
            case "S", "s":
                guard let x2 = sc.number(), let y2 = sc.number(), let x = sc.number(), let y = sc.number() else { return }
                let c1 = lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let c2 = pt(x2, y2), end = pt(x, y)
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2; current = end
            case "A", "a":
                guard let rx = sc.number(), let ry = sc.number(), let rot = sc.number(),
                      let large = sc.flag(), let sweep = sc.flag(),
                      let x = sc.number(), let y = sc.number() else { return }
                let end = pt(x, y)
                addArc(to: &path, from: current, to: end, rx: rx, ry: ry, rotation: rot, large: large, sweep: sweep)
                current = end; lastControl = nil
            case "Z", "z":
                path.closeSubpath(); current = start; lastControl = nil
                if !sc.atNumber { continue }
                return
            default:
                return
            }
        }
    }

    /// SVG endpoint arc → cubic Béziers (SVG spec F.6.5).
    static func addArc(to path: inout Path, from p1: CGPoint, to p2: CGPoint, rx rx0: CGFloat, ry ry0: CGFloat,
                       rotation: CGFloat, large: Bool, sweep: Bool) {
        var rx = abs(rx0), ry = abs(ry0)
        guard rx > 0, ry > 0, p1 != p2 else { path.addLine(to: p2); return }
        let phi = rotation * .pi / 180
        let cosP = cos(phi), sinP = sin(phi)
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        let x1p = cosP * dx + sinP * dy
        let y1p = -sinP * dx + cosP * dy
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 { let s = sqrt(lambda); rx *= s; ry *= s }
        let num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        let den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        var coef = den == 0 ? 0 : sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cxp = coef * rx * y1p / ry
        let cyp = -coef * ry * x1p / rx
        let cx = cosP * cxp - sinP * cyp + (p1.x + p2.x) / 2
        let cy = sinP * cxp + cosP * cyp + (p1.y + p2.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let theta1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var delta = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int(ceil(abs(delta) / (.pi / 2) - 0.001)))
        let step = delta / CGFloat(segments)
        let k = 4 / 3 * tan(step / 4)
        func point(_ t: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cos(t) * cosP - ry * sin(t) * sinP, y: cy + rx * cos(t) * sinP + ry * sin(t) * cosP)
        }
        func deriv(_ t: CGFloat) -> CGPoint {
            CGPoint(x: -rx * sin(t) * cosP - ry * cos(t) * sinP, y: -rx * sin(t) * sinP + ry * cos(t) * cosP)
        }
        var t = theta1
        for index in 0..<segments {
            let t2 = t + step
            let a = point(t), b = index == segments - 1 ? p2 : point(t2)
            let da = deriv(t), db = deriv(t2)
            path.addCurve(to: b,
                          control1: CGPoint(x: a.x + k * da.x, y: a.y + k * da.y),
                          control2: CGPoint(x: b.x - k * db.x, y: b.y - k * db.y))
            t = t2
        }
    }
}
