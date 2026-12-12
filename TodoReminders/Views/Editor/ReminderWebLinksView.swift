import SwiftUI
import LinkPresentation

private extension BackupJSON {
    var numberValue: Double? {
        switch self {
        case .int(let v): Double(v)
        case .double(let v): v
        default: nil
        }
    }
}

enum WebLinkHelper {
    private static let statePriority = ["scroll", "video", "audio", "horizontal", "form", "zoom", "player"]
    private static let titleCache = NSCache<NSString, NSString>()

    static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        let hasScheme = trimmed.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://"#, options: .regularExpression) != nil
        let candidate = hasScheme ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              (components.user ?? "").isEmpty,
              (components.password ?? "").isEmpty,
              let host = components.host, !host.isEmpty else {
            return nil
        }
        if !hasScheme && !host.contains(".") && host.lowercased() != "localhost" && !host.hasPrefix("[") {
            return nil
        }
        guard let href = components.url?.absoluteString, href.count <= 8_192 else { return nil }
        return href
    }

    static func hostLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
        if let host = URLComponents(string: candidate)?.host, !host.isEmpty {
            return host.replacingOccurrences(of: #"^www\."#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return trimmed
    }

    static func resolve(url: String, webLinks: [ReminderWebLink]) -> [ReminderWebLink] {
        var result: [ReminderWebLink] = []
        var seen = Set<String>()
        func consider(_ candidate: ReminderWebLink) {
            guard let norm = normalize(candidate.url), seen.insert(norm).inserted else { return }
            result.append(ReminderWebLink(
                url: norm,
                title: String(candidate.title.prefix(2_000)),
                icon: String(candidate.icon.prefix(24_000)),
                state: candidate.state
            ))
        }
        if !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let urlNorm = normalize(url)
            let match = urlNorm.flatMap { norm in webLinks.first { normalize($0.url) == norm } }
            consider(match ?? ReminderWebLink(url: url))
        }
        for link in webLinks { consider(link) }
        return result
    }

    static func fetchTitle(for rawUrl: String) async -> String? {
        guard let norm = normalize(rawUrl), let url = URL(string: norm) else { return nil }
        if let cached = titleCache.object(forKey: norm as NSString) {
            return cached as String
        }
        if let meta = try? await LPMetadataProvider().startFetchingMetadata(for: url),
           let title = meta.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            let trimmed = String(title.prefix(500))
            titleCache.setObject(trimmed as NSString, forKey: norm as NSString)
            return trimmed
        }
        return nil
    }

    struct ParsedState {
        let at: Date?
        let isProtected: Bool
        let metrics: [Metric]

        struct Metric: Identifiable {
            let id: String
            let label: String
            let value: String
            let systemImage: String
        }
    }

    static func parseState(_ json: BackupJSON?) -> ParsedState? {
        guard let obj = json?.object,
              let rawFeatures = obj["features"]?.array?.compactMap({ $0.string }).filter({ !$0.isEmpty }),
              !rawFeatures.isEmpty else {
            return nil
        }
        var ordered: [String] = []
        var seen = Set<String>()
        for id in statePriority where rawFeatures.contains(id) && seen.insert(id).inserted { ordered.append(id) }
        for id in rawFeatures where seen.insert(id).inserted { ordered.append(id) }

        let progress = obj["progress"]?.object
        let labels = obj["labels"]?.object
        let isZh = Locale.current.language.languageCode?.identifier == "zh"

        let metrics = ordered.map { id -> ParsedState.Metric in
            let labelObj = labels?[id]?.object
            let fallback = (isZh ? labelObj?["zh"]?.string : labelObj?["en"]?.string)
            let title = localizedLabel(for: id, fallback: fallback)
            let rawVal = progress?[id]
            let valueText: String
            if (id == "scroll" || id == "horizontal"), let pObj = rawVal?.object {
                if let pct = pObj["percent"]?.numberValue {
                    valueText = "\(Int(pct.rounded()))%"
                } else if let px = pObj["pixels"]?.numberValue {
                    valueText = "\(Int(px.rounded())) px"
                } else {
                    valueText = ""
                }
            } else if (id == "video" || id == "audio"), let pObj = rawVal?.object {
                let start = pObj["time"]?.numberValue.map(formatDuration) ?? ""
                if !start.isEmpty, let dur = pObj["duration"]?.numberValue {
                    valueText = "\(start) / \(formatDuration(dur))"
                } else {
                    valueText = start
                }
            } else if let num = rawVal?.numberValue {
                let text = num.truncatingRemainder(dividingBy: 1) == 0 ? String(Int64(num)) : String(num)
                if id == "zoom" { valueText = "\(text)%" }
                else if id == "player" { valueText = "\(text)×" }
                else { valueText = text }
            } else {
                valueText = ""
            }
            return ParsedState.Metric(id: id, label: title, value: valueText, systemImage: systemImage(for: id))
        }

        let atDate = obj["at"]?.numberValue.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000.0) : nil }
        return ParsedState(
            at: atDate,
            isProtected: obj["protected"]?.bool ?? false,
            metrics: metrics
        )
    }

    private static func formatDuration(_ rawSeconds: Double) -> String {
        let total = max(0, Int(rawSeconds))
        let h = total / 3600
        let m = (total / 60) % 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    private static func localizedLabel(for id: String, fallback: String?) -> String {
        switch id {
        case "scroll": return String(localized: "Scroll position")
        case "horizontal": return String(localized: "Horizontal scroll")
        case "video": return String(localized: "Video progress")
        case "audio": return String(localized: "Audio progress")
        case "zoom": return String(localized: "Page zoom")
        case "player": return String(localized: "Player settings")
        case "selection": return String(localized: "Text selection")
        case "caret": return String(localized: "Text cursor")
        case "form": return String(localized: "Form fields")
        case "search": return String(localized: "Search terms")
        case "filters": return String(localized: "Filters")
        case "sort": return String(localized: "Sort order")
        case "pagination": return String(localized: "Page number controls")
        case "details": return String(localized: "Expandable sections")
        case "webTabs": return String(localized: "Page tabs")
        case "webSidebar": return String(localized: "Page sidebar")
        case "password": return String(localized: "Passwords")
        case "card": return String(localized: "Credit card details")
        case "cvv": return String(localized: "CVV")
        case "offline": return String(localized: "Offline article")
        case "selectedText": return String(localized: "Selected text")
        case "highlight": return String(localized: "Highlight and note")
        case "code": return String(localized: "Code snippet")
        case "links": return String(localized: "Selected links")
        case "tables": return String(localized: "Tables")
        case "images": return String(localized: "Images")
        case "captureView": return String(localized: "Capture view")
        case "capturePage": return String(localized: "Capture page")
        default:
            if let fallback, !fallback.isEmpty { return fallback }
            return id
        }
    }

    private static func systemImage(for id: String) -> String {
        switch id {
        case "scroll": "line.3.horizontal"
        case "horizontal": "arrow.left.and.right"
        case "video": "play.circle"
        case "audio": "headphones"
        case "zoom": "magnifyingglass"
        case "player": "gearshape"
        case "selection": "text.badge.plus"
        case "caret": "pencil"
        case "form": "list.bullet"
        case "search": "magnifyingglass"
        case "filters": "line.3.horizontal.decrease"
        case "sort": "arrow.up.arrow.down"
        case "pagination": "doc.on.doc"
        case "details": "chevron.down"
        case "webTabs": "doc.on.doc"
        case "webSidebar": "sidebar.left"
        case "password": "key.fill"
        case "card": "creditcard.fill"
        case "cvv": "key.fill"
        case "offline": "book.fill"
        case "selectedText": "doc.fill"
        case "highlight": "pencil"
        case "code": "chevron.left.forwardslash.chevron.right"
        case "links": "link"
        case "tables": "tablecells"
        case "images": "photo"
        case "captureView", "capturePage": "camera"
        default: "bookmark.fill"
        }
    }
}

/// Reminder row pill chip `[favicon host]` + optional gray `+N` pill next to it; tapping opens Links and state.
struct ReminderWebLinksPillRow: View {
    let links: [ReminderWebLink]

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    @State private var activeSelectedUrl: String? = nil

    private var pillFill: Color {
        isPixel ? px.panelShade : (colorScheme == .dark
            ? Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255)
            : Color(red: 0xE5 / 255, green: 0xE5 / 255, blue: 0xEA / 255))
    }

    var body: some View {
        if let first = links.first {
            let host = WebLinkHelper.hostLabel(first.url)
            let extra = links.count - 1
            HStack(spacing: 6) {
                Button {
                    activeSelectedUrl = first.url
                } label: {
                    HStack(spacing: 6) {
                        ReminderWebsiteIcon(url: URL(string: first.url))
                        Text(host.isEmpty ? first.url : host)
                            .font(.system(size: 14))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(ListPixelSurface(fill: pillFill))
                }
                .buttonStyle(.borderless)

                if extra > 0 {
                    Button {
                        activeSelectedUrl = first.url
                    } label: {
                        Text("+\(extra)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(ListPixelSurface(fill: pillFill))
                    }
                    .buttonStyle(.borderless)
                }
            }
            .sheet(isPresented: Binding(
                get: { activeSelectedUrl != nil },
                set: { if !$0 { activeSelectedUrl = nil } }
            )) {
                LinksAndStateSheet(
                    links: .constant(links),
                    initialSelectedUrl: activeSelectedUrl,
                    editable: false
                )
                .appStores()
            }
        }
    }
}

/// Editor rows for existing links (`title` + `N saved` + chevron) and `Add new URL` input.
struct ReminderWebLinksEditorRows<Field: Hashable>: View {
    @Binding var url: String
    @Binding var webLinks: [ReminderWebLink]
    @Binding var pendingUrl: String
    var editable: Bool = true
    var focus: FocusState<Field?>.Binding?
    var field: Field?
    @FocusState private var ownFocus: Bool

    @State private var sheetSelectedUrl: String? = nil
    @State private var alertMessage: String? = nil

    init(
        url: Binding<String>,
        webLinks: Binding<[ReminderWebLink]>,
        pendingUrl: Binding<String>,
        editable: Bool = true
    ) where Field == Never {
        self._url = url
        self._webLinks = webLinks
        self._pendingUrl = pendingUrl
        self.editable = editable
        self.focus = nil
        self.field = nil
    }

    init(
        url: Binding<String>,
        webLinks: Binding<[ReminderWebLink]>,
        pendingUrl: Binding<String>,
        editable: Bool = true,
        focus: FocusState<Field?>.Binding,
        field: Field
    ) {
        self._url = url
        self._webLinks = webLinks
        self._pendingUrl = pendingUrl
        self.editable = editable
        self.focus = focus
        self.field = field
    }

    private var resolvedLinks: [ReminderWebLink] {
        WebLinkHelper.resolve(url: url, webLinks: webLinks)
    }

    private var isFocused: Bool {
        if let focus, let field { return focus.wrappedValue == field }
        return ownFocus
    }

    var body: some View {
        let currentLinks = resolvedLinks
        Group {
            ForEach(currentLinks) { link in
                let parsed = WebLinkHelper.parseState(link.state)
                let savedCount = parsed?.metrics.count ?? 0
                let host = WebLinkHelper.hostLabel(link.url)
                let displayTitle = link.title.isEmpty ? (host.isEmpty ? link.url : host) : link.title
                Button {
                    if editable && !pendingUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        _ = commitPending()
                    }
                    if webLinks.isEmpty && !url.isEmpty {
                        webLinks = currentLinks
                    }
                    sheetSelectedUrl = link.url
                } label: {
                    HStack(spacing: 8) {
                        ReminderWebsiteIcon(url: URL(string: link.url))
                        Text(displayTitle)
                            .font(.system(size: 15))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 6)
                        if savedCount > 0 {
                            Text("\(savedCount) saved")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .task(id: link.url + "|" + link.title) {
                    guard link.title.isEmpty, let fetched = await WebLinkHelper.fetchTitle(for: link.url) else { return }
                    var next = WebLinkHelper.resolve(url: url, webLinks: webLinks)
                    if let idx = next.firstIndex(where: { $0.url == link.url && $0.title.isEmpty }) {
                        next[idx].title = fetched
                        webLinks = next
                        url = next.first?.url ?? ""
                    }
                }
            }

            if editable {
                Group {
                    if let focus, let field {
                        addInput.focused(focus, equals: field)
                    } else {
                        addInput.focused($ownFocus)
                    }
                }
                .onChange(of: isFocused) { _, focused in
                    if !focused && !pendingUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        _ = commitPending()
                    }
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { sheetSelectedUrl != nil },
            set: { if !$0 { sheetSelectedUrl = nil } }
        )) {
            LinksAndStateSheet(
                links: Binding(
                    get: { WebLinkHelper.resolve(url: url, webLinks: webLinks) },
                    set: { updated in
                        webLinks = updated
                        url = updated.first?.url ?? ""
                    }
                ),
                initialSelectedUrl: sheetSelectedUrl,
                editable: editable
            )
            .appStores()
        }
    }

    private var addInput: some View {
        TextField("Add new URL", text: $pendingUrl)
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit { _ = commitPending() }
            .alert(alertMessage ?? "", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            }
    }

    @discardableResult
    private func commitPending() -> Bool {
        let raw = pendingUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return true }
        guard let norm = WebLinkHelper.normalize(raw) else {
            alertMessage = String(localized: "Enter a valid URL.")
            return false
        }
        var current = WebLinkHelper.resolve(url: url, webLinks: webLinks)
        if current.contains(where: { WebLinkHelper.normalize($0.url) == norm }) {
            alertMessage = String(localized: "That URL is already added.")
            return false
        }
        current.append(ReminderWebLink(url: norm))
        webLinks = current
        url = current.first?.url ?? ""
        pendingUrl = ""
        Task {
            if let fetched = await WebLinkHelper.fetchTitle(for: norm) {
                var latest = WebLinkHelper.resolve(url: url, webLinks: webLinks)
                if let idx = latest.firstIndex(where: { $0.url == norm && $0.title.isEmpty }) {
                    latest[idx].title = fetched
                    webLinks = latest
                    url = latest.first?.url ?? ""
                }
            }
        }
        return true
    }
}

struct LinksAndStateSheet: View {
    @Binding var links: [ReminderWebLink]
    let initialSelectedUrl: String?
    let editable: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var expandedUrls: Set<String> = []
    @State private var alertMessage: String? = nil

    var body: some View {
        NavigationStack {
            AppForm {
                ForEach(links) { link in
                    LinkSnapshotSection(
                        link: link,
                        allLinks: links,
                        isExpanded: expandedUrls.contains(link.url),
                        editable: editable,
                        onToggleExpand: {
                            if expandedUrls.contains(link.url) { expandedUrls.remove(link.url) }
                            else { expandedUrls.insert(link.url) }
                        },
                        onOpenURL: { target in
                            if let u = URL(string: target) { openURL(u) }
                        },
                        onUpdateUrl: { newRaw in
                            updateUrl(for: link, to: newRaw)
                        },
                        onRemove: {
                            var next = links
                            next.removeAll { $0.url == link.url }
                            links = next
                            if next.isEmpty { dismiss() }
                        }
                    )
                }
            }
            .navigationTitle("Links and state")
            .menusPixelPage(title: "Links and state")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                        .tint(.primary)
                        .keyboardShortcut(.cancelAction)
                }
                .pixelHidesGlass()
            }
            .alert(alertMessage ?? "", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            }
            .onAppear {
                if expandedUrls.isEmpty {
                    let target = initialSelectedUrl ?? links.first?.url
                    if let target { expandedUrls.insert(target) }
                }
            }
        }
    }

    private func updateUrl(for link: ReminderWebLink, to raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != link.url else { return false }
        guard let norm = WebLinkHelper.normalize(trimmed) else {
            alertMessage = String(localized: "Enter a valid URL.")
            return false
        }
        if links.contains(where: { $0.url != link.url && WebLinkHelper.normalize($0.url) == norm }) {
            alertMessage = String(localized: "That URL is already added.")
            return false
        }
        var next = links
        if let idx = next.firstIndex(where: { $0.url == link.url }) {
            next[idx] = ReminderWebLink(url: norm)
        }
        expandedUrls.remove(link.url)
        expandedUrls.insert(norm)
        links = next
        Task {
            if let fetched = await WebLinkHelper.fetchTitle(for: norm) {
                var latest = links
                if let idx = latest.firstIndex(where: { $0.url == norm && $0.title.isEmpty }) {
                    latest[idx].title = fetched
                    links = latest
                }
            }
        }
        return true
    }
}

private struct LinkSnapshotSection: View {
    let link: ReminderWebLink
    let allLinks: [ReminderWebLink]
    let isExpanded: Bool
    let editable: Bool
    let onToggleExpand: () -> Void
    let onOpenURL: (String) -> Void
    let onUpdateUrl: (String) -> Bool
    let onRemove: () -> Void

    @State private var editUrlText: String = ""
    @State private var showMoreState: Bool = false
    @FocusState private var urlFieldFocused: Bool

    var body: some View {
        let parsed = WebLinkHelper.parseState(link.state)
        let host = WebLinkHelper.hostLabel(link.url)
        let displayTitle = link.title.isEmpty ? (host.isEmpty ? link.url : host) : link.title

        Section {
            Button(action: onToggleExpand) {
                HStack(spacing: 10) {
                    ReminderWebsiteIcon(url: URL(string: link.url))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayTitle)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let parsed, !parsed.metrics.isEmpty {
                            compactSummary(metrics: parsed.metrics)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Button {
                    onOpenURL(link.url)
                } label: {
                    Text(link.url)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.blue)
                        .underline()
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                if let parsed, !parsed.metrics.isEmpty {
                    if let at = parsed.at {
                        Text(at.formatted(date: .numeric, time: .shortened))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    if parsed.isProtected {
                        Text("Protected page state")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    let primary = Array(parsed.metrics.prefix(3))
                    let extra = Array(parsed.metrics.dropFirst(3))
                    ForEach(primary) { metric in
                        metricRow(metric)
                    }
                    if !extra.isEmpty {
                        Button {
                            withAnimation(.snappy) { showMoreState.toggle() }
                        } label: {
                            HStack {
                                Text("More page state")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: showMoreState ? "chevron.up" : "chevron.down")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        if showMoreState {
                            ForEach(extra) { metric in
                                metricRow(metric)
                            }
                        }
                    }
                }

                Button("Open URL") {
                    onOpenURL(link.url)
                }

                if editable {
                    TextField("URL", text: $editUrlText)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($urlFieldFocused)
                        .foregroundStyle(.secondary)
                        .onAppear { editUrlText = link.url }
                        .onChange(of: link.url) { _, newUrl in
                            if !urlFieldFocused { editUrlText = newUrl }
                        }
                        .onChange(of: urlFieldFocused) { _, focused in
                            if !focused && !onUpdateUrl(editUrlText) {
                                editUrlText = link.url
                            }
                        }
                        .onSubmit {
                            if onUpdateUrl(editUrlText) {
                                editUrlText = WebLinkHelper.normalize(editUrlText) ?? editUrlText
                                urlFieldFocused = false
                            } else {
                                editUrlText = link.url
                            }
                        }

                    Button("Remove URL", role: .destructive, action: onRemove)
                }
            }
        }
        .pixelFormSection()
    }

    @ViewBuilder
    private func compactSummary(metrics: [WebLinkHelper.ParsedState.Metric]) -> some View {
        let detailed = Array(metrics.filter { !$0.value.isEmpty }.prefix(2))
        let detailedIds = Set(detailed.map(\.id))
        let others = Array(metrics.filter { !detailedIds.contains($0.id) }.prefix(4))
        HStack(spacing: 8) {
            ForEach(detailed) { item in
                HStack(spacing: 4) {
                    Image(systemName: item.systemImage)
                        .font(.system(size: 11))
                    Text(item.value)
                        .font(.system(size: 12))
                        .monospacedDigit()
                }
                .foregroundStyle(.secondary)
            }
            if !others.isEmpty {
                HStack(spacing: 5) {
                    ForEach(others) { item in
                        Image(systemName: item.systemImage)
                            .font(.system(size: 11))
                    }
                }
                .foregroundStyle(.secondary.opacity(0.85))
            }
        }
    }

    private func metricRow(_ metric: WebLinkHelper.ParsedState.Metric) -> some View {
        HStack(spacing: 8) {
            Image(systemName: metric.systemImage)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(metric.label)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if !metric.value.isEmpty {
                Text(metric.value)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}
