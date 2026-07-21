import SwiftUI
import AppKit

struct BlackboardView: View {
    @ObservedObject private var store = TabStore.shared

    var body: some View {
        Group {
            if store.activeTabKind == .canvas {
                NativeCanvasView(tabID: store.activeID)
            } else {
                NativeTextView(tabID: store.activeID)
            }
        }
        .background(Color.clear)
    }
}

struct TitlebarTabBar: View {
    @ObservedObject var store: TabStore = .shared

    var body: some View {
        if store.tabs.count > 1 {
            HStack(spacing: 5) {
                ForEach(store.tabs) { tab in
                    TabIcon(isActive: tab.id == store.activeID, isCanvas: tab.kind == .canvas)
                        .contentShape(Rectangle())
                        .onTapGesture { store.selectTab(id: tab.id) }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
    }
}

// MARK: - Tab store

final class TabStore: ObservableObject {
    enum TabKind: String, Codable { case text, canvas }

    struct Tab: Codable, Identifiable, Equatable {
        let id: UUID
        var name: String
        var kind: TabKind

        init(id: UUID, name: String, kind: TabKind = .text) {
            self.id = id; self.name = name; self.kind = kind
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            kind = try c.decodeIfPresent(TabKind.self, forKey: .kind) ?? .text
        }
    }

    private struct Metadata: Codable {
        var tabs: [Tab]
        var activeID: UUID
    }

    static let shared = TabStore()

    static let baseDir: URL = {
        // Resolved at build time: <repo>/Sources/blackboard/BlackboardView.swift → <repo>/data
        let source = URL(fileURLWithPath: #filePath)
        let repoRoot = source
            .deletingLastPathComponent()   // blackboard/
            .deletingLastPathComponent()   // Sources/
            .deletingLastPathComponent()   // <repo>
        let url = repoRoot.appendingPathComponent("data", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static let metadataURL: URL = baseDir.appendingPathComponent("tabs.json")
    private static let legacyFileURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("blackboard.txt")

    @Published private(set) var tabs: [Tab] = []
    @Published private(set) var activeID: UUID = UUID()
    @Published var showMosaic = false

    private init() { load() }

    static func fileURL(for id: UUID) -> URL {
        baseDir.appendingPathComponent("\(id.uuidString).md")
    }

    static func colorsURL(for id: UUID) -> URL {
        baseDir.appendingPathComponent("\(id.uuidString).colors.json")
    }

    static func strokesURL(for id: UUID) -> URL {
        baseDir.appendingPathComponent("\(id.uuidString).strokes.json")
    }

    var activeTabKind: TabKind {
        tabs.first { $0.id == activeID }?.kind ?? .text
    }

    private func load() {
        if let data = try? Data(contentsOf: Self.metadataURL),
           let meta = try? JSONDecoder().decode(Metadata.self, from: data),
           !meta.tabs.isEmpty {
            tabs = meta.tabs
            activeID = meta.tabs.contains { $0.id == meta.activeID } ? meta.activeID : meta.tabs[0].id
            migrateToMarkdown()
            pruneEmptyFiles()
            return
        }

        let first = Tab(id: UUID(), name: "tab 1")
        if let legacy = try? String(contentsOf: Self.legacyFileURL, encoding: .utf8), !legacy.isEmpty {
            try? legacy.write(to: Self.fileURL(for: first.id), atomically: true, encoding: .utf8)
        }
        tabs = [first]
        activeID = first.id
        persist()
    }

    private func migrateToMarkdown() {
        let fm = FileManager.default
        for tab in tabs where tab.kind == .text {
            let old = Self.baseDir.appendingPathComponent("\(tab.id.uuidString).txt")
            let new = Self.fileURL(for: tab.id)
            if fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) {
                try? fm.moveItem(at: old, to: new)
            }
        }
    }

    private func pruneEmptyFiles() {
        let fm = FileManager.default
        let tabIDs = Set(tabs.map { $0.id.uuidString })
        guard let entries = try? fm.contentsOfDirectory(at: Self.baseDir,
                                                        includingPropertiesForKeys: [.fileSizeKey],
                                                        options: [.skipsHiddenFiles]) else { return }
        for url in entries where url.pathExtension == "md" {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size == 0 { try? fm.removeItem(at: url) }
        }
        for url in entries where url.lastPathComponent.hasSuffix(".colors.json") {
            let stem = url.lastPathComponent.replacingOccurrences(of: ".colors.json", with: "")
            if !tabIDs.contains(stem) { try? fm.removeItem(at: url) }
        }
        for url in entries where url.lastPathComponent.hasSuffix(".strokes.json") {
            let stem = url.lastPathComponent.replacingOccurrences(of: ".strokes.json", with: "")
            if !tabIDs.contains(stem) { try? fm.removeItem(at: url) }
        }
    }

    private func persist() {
        let meta = Metadata(tabs: tabs, activeID: activeID)
        if let data = try? JSONEncoder().encode(meta) {
            try? data.write(to: Self.metadataURL)
        }
    }

    func newTab() {
        let tab = Tab(id: UUID(), name: "tab \(tabs.count + 1)")
        tabs.append(tab)
        activeID = tab.id
        persist()
    }

    func newCanvasTab() {
        let tab = Tab(id: UUID(), name: "canvas \(tabs.count + 1)", kind: .canvas)
        tabs.append(tab)
        activeID = tab.id
        persist()
    }

    func closeActiveTab() {
        guard let idx = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        let removed = tabs.remove(at: idx)
        try? FileManager.default.removeItem(at: Self.fileURL(for: removed.id))
        try? FileManager.default.removeItem(at: Self.colorsURL(for: removed.id))
        try? FileManager.default.removeItem(at: Self.strokesURL(for: removed.id))

        if tabs.isEmpty {
            let tab = Tab(id: UUID(), name: "tab 1")
            tabs = [tab]
            activeID = tab.id
        } else {
            activeID = tabs[min(idx, tabs.count - 1)].id
        }
        persist()
    }

    func selectTab(id: UUID) {
        guard tabs.contains(where: { $0.id == id }), id != activeID else { return }
        activeID = id
        persist()
    }

    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectTab(id: tabs[index].id)
    }
}

// MARK: - Tab icon

private struct TabIcon: View {
    let isActive: Bool
    var isCanvas = false

    var body: some View {
        Group {
            if isCanvas {
                if isActive {
                    Circle().fill(Color.white.opacity(0.28))
                } else {
                    Circle().stroke(Color.white.opacity(0.22), lineWidth: 1)
                }
            } else {
                let shape = RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                if isActive {
                    shape.fill(Color.white.opacity(0.28))
                } else {
                    shape.stroke(Color.white.opacity(0.22), lineWidth: 1)
                }
            }
        }
        .frame(width: 14, height: 11)
    }
}

// MARK: - Mosaic view

struct MosaicView: View {
    @ObservedObject private var store = TabStore.shared

    private let columns = [
        GridItem(.adaptive(minimum: 240, maximum: 360), spacing: 24)
    ]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(store.tabs) { tab in
                    MosaicCard(tab: tab)
                        .onTapGesture {
                            store.selectTab(id: tab.id)
                            store.showMosaic = false
                        }
                }
            }
            .padding(48)
        }
        .background(Color.clear)
    }
}

private struct MosaicCard: View {
    let tab: TabStore.Tab

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tab.name)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white.opacity(0.85))

            if tab.kind == .canvas {
                CanvasPreview(tabID: tab.id)
                    .frame(height: 140)
                    .clipped()
            } else {
                Text(Self.textPreview(for: tab.id))
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(14)
                    .multilineTextAlignment(.leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 280, alignment: .topLeading)
        .padding(18)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
    }

    static func textPreview(for id: UUID) -> String {
        let url = TabStore.fileURL(for: id)
        let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let cleaned = raw
            .replacingOccurrences(of: "- [x] ", with: "[x] ")
            .replacingOccurrences(of: "- [ ] ", with: "[ ] ")
            .replacingOccurrences(of: "### ", with: "")
            .replacingOccurrences(of: "## ", with: "")
            .replacingOccurrences(of: "# ", with: "")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "> ", with: "")
        return String(cleaned.prefix(500))
    }
}

struct CanvasPreview: NSViewRepresentable {
    let tabID: UUID

    func makeNSView(context: Context) -> CanvasPreviewNSView {
        let view = CanvasPreviewNSView()
        view.loadStrokes(for: tabID)
        return view
    }

    func updateNSView(_ nsView: CanvasPreviewNSView, context: Context) {
        nsView.loadStrokes(for: tabID)
    }
}

final class CanvasPreviewNSView: NSView {
    private var strokes: [Stroke] = []

    func loadStrokes(for id: UUID) {
        let url = TabStore.strokesURL(for: id)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([Stroke].self, from: data) {
            strokes = decoded
        } else {
            strokes = []
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !strokes.isEmpty else { return }

        let allPoints = strokes.flatMap { $0.points }
        guard !allPoints.isEmpty else { return }
        let minX = allPoints.map(\.x).min()!
        let minY = allPoints.map(\.y).min()!
        let maxX = allPoints.map(\.x).max()!
        let maxY = allPoints.map(\.y).max()!
        let contentW = maxX - minX
        let contentH = maxY - minY
        guard contentW > 0, contentH > 0 else { return }

        let inset: CGFloat = 8
        let availW = bounds.width - inset * 2
        let availH = bounds.height - inset * 2
        let scale = min(availW / contentW, availH / contentH, 1.0)
        let offsetX = inset + (availW - contentW * scale) / 2 - minX * scale
        let offsetY = inset + (availH - contentH * scale) / 2 - minY * scale

        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: offsetX, yBy: offsetY)
        transform.scaleX(by: scale, yBy: scale)
        transform.concat()

        for stroke in strokes {
            guard stroke.points.count >= 2 else { continue }
            chalkColors[min(stroke.colorIndex, chalkColors.count - 1)].setStroke()
            let path = NSBezierPath()
            path.lineWidth = 2.5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: stroke.points[0])
            for i in 1..<stroke.points.count {
                path.line(to: stroke.points[i])
            }
            path.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - Text view

private let textColor = NSColor(white: 0.9, alpha: 1.0)
private let dimTextColor = NSColor(white: 0.62, alpha: 1.0)
private let codeTextColor = NSColor(white: 0.75, alpha: 1.0)
private let defaultFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
private let monoFont = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
private let boldFont = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
private let italicFont: NSFont = {
    NSFontManager.shared.convert(NSFont.systemFont(ofSize: NSFont.systemFontSize), toHaveTrait: .italicFontMask)
}()
private let commentTextColor = NSColor(white: 0.5, alpha: 1.0)
private let headingFonts: [NSFont] = [
    NSFont.boldSystemFont(ofSize: 24),
    NSFont.boldSystemFont(ofSize: 20),
    NSFont.boldSystemFont(ofSize: 17),
]

private let chalkColorKey = NSAttributedString.Key("chalkColor")
let chalkColors: [NSColor] = [
    NSColor(white: 0.9, alpha: 1.0),
    NSColor(red: 0.60, green: 0.78, blue: 0.95, alpha: 1.0),
    NSColor(red: 0.95, green: 0.88, blue: 0.58, alpha: 1.0),
    NSColor(red: 0.95, green: 0.65, blue: 0.70, alpha: 1.0),
]

struct Stroke: Codable {
    var points: [CGPoint]
    var colorIndex: Int
}

struct NativeTextView: NSViewRepresentable {
    let tabID: UUID

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        guard let textView = scroll.documentView as? NSTextView else { return scroll }

        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = true
        textView.isAutomaticDashSubstitutionEnabled = true
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = true
        textView.isAutomaticLinkDetectionEnabled = true
        textView.isAutomaticDataDetectionEnabled = true
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.usesAdaptiveColorMappingForDarkAppearance = false

        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = NSSize(width: 16, height: 16)

        textView.font = defaultFont
        textView.textColor = textColor
        textView.insertionPointColor = textColor
        textView.typingAttributes = [.font: defaultFont, .foregroundColor: textColor, chalkColorKey: 0]
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor.white.withAlphaComponent(0.25),
            .foregroundColor: textColor
        ]

        let layoutDelegate = HiddenGlyphLayoutDelegate()
        textView.layoutManager?.delegate = layoutDelegate
        context.coordinator.layoutDelegate = layoutDelegate
        context.coordinator.textView = textView
        context.coordinator.currentTabID = tabID

        context.coordinator.loadContent(into: textView)
        context.coordinator.installKeyMonitor()
        context.coordinator.installClickMonitor()

        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? NSTextView else { return }
        if context.coordinator.currentTabID != tabID {
            context.coordinator.saveContent(from: tv)
            context.coordinator.currentTabID = tabID
            context.coordinator.loadContent(into: tv)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var textView: NSTextView?
        var layoutDelegate: HiddenGlyphLayoutDelegate?
        var currentTabID: UUID?
        private var monitor: Any?
        private var clickMonitor: Any?
        private var isApplyingAttributes = false
        private var activeChalkIndex = 0

        deinit {
            if let m = monitor { NSEvent.removeMonitor(m) }
            if let m = clickMonitor { NSEvent.removeMonitor(m) }
        }


        func loadContent(into tv: NSTextView) {
            guard let id = currentTabID else { return }
            let url = TabStore.fileURL(for: id)
            isApplyingAttributes = true
            let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            tv.string = Self.markdownToEditor(raw)
            if let storage = tv.textStorage {
                let range = NSRange(location: 0, length: storage.length)
                storage.addAttribute(.foregroundColor, value: textColor, range: range)
                storage.addAttribute(.font, value: defaultFont, range: range)
                storage.addAttribute(chalkColorKey, value: 0, range: range)
                loadColors(into: storage, from: TabStore.colorsURL(for: id))
            }
            tv.undoManager?.removeAllActions()
            applyInlineFormatting(tv)
            isApplyingAttributes = false
        }

        private func loadColors(into storage: NSTextStorage, from url: URL) {
            guard let data = try? Data(contentsOf: url),
                  let runs = try? JSONSerialization.jsonObject(with: data) as? [[String: Int]]
            else { return }
            for run in runs {
                guard let loc = run["l"], let len = run["n"], let color = run["c"],
                      loc >= 0, len > 0, loc + len <= storage.length
                else { continue }
                storage.addAttribute(chalkColorKey, value: color, range: NSRange(location: loc, length: len))
            }
        }

        func saveContent(from tv: NSTextView) {
            guard let id = currentTabID else { return }
            let url = TabStore.fileURL(for: id)
            let colorsURL = TabStore.colorsURL(for: id)
            if tv.string.isEmpty {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: colorsURL)
            } else {
                let markdown = Self.editorToMarkdown(tv.string)
                try? markdown.write(to: url, atomically: true, encoding: .utf8)
                saveColors(from: tv, to: colorsURL)
            }
        }

        private func saveColors(from tv: NSTextView, to url: URL) {
            guard let storage = tv.textStorage, storage.length > 0 else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            var runs: [[String: Int]] = []
            var pos = 0
            while pos < storage.length {
                var range = NSRange()
                let idx = storage.attribute(chalkColorKey, at: pos, effectiveRange: &range) as? Int ?? 0
                if idx != 0 {
                    runs.append(["l": range.location, "n": range.length, "c": idx])
                }
                pos = NSMaxRange(range)
            }
            if runs.isEmpty {
                try? FileManager.default.removeItem(at: url)
            } else if let data = try? JSONSerialization.data(withJSONObject: runs) {
                try? data.write(to: url, options: .atomic)
            }
        }

        static func markdownToEditor(_ text: String) -> String {
            text.components(separatedBy: "\n").map { line in
                let indent = line.prefix(while: { $0 == " " || $0 == "\t" })
                let rest = line.dropFirst(indent.count)
                if rest.hasPrefix("- [x] ") {
                    return String(indent) + "● " + String(rest.dropFirst(6))
                } else if rest.hasPrefix("- [ ] ") {
                    return String(indent) + "○ " + String(rest.dropFirst(6))
                }
                return line
            }.joined(separator: "\n")
        }

        static func editorToMarkdown(_ text: String) -> String {
            text.components(separatedBy: "\n").map { line in
                let indent = line.prefix(while: { $0 == " " || $0 == "\t" })
                let rest = line.dropFirst(indent.count)
                if rest.hasPrefix("● ") {
                    return String(indent) + "- [x] " + String(rest.dropFirst(2))
                } else if rest.hasPrefix("○ ") {
                    return String(indent) + "- [ ] " + String(rest.dropFirst(2))
                }
                return line
            }.joined(separator: "\n")
        }

        func installKeyMonitor() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self = self else { return event }
                let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
                let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
                guard let tv = event.window?.firstResponder as? NSTextView else { return event }

                if flags == .control, key == "s" {
                    self.toggleStrikethrough(on: tv)
                    return nil
                }
                if flags == .control, key == "b" {
                    self.toggleInlineWrap("**", on: tv)
                    return nil
                }
                if flags == .control, key == "i" {
                    self.toggleInlineWrap("*", on: tv)
                    return nil
                }
                if flags == .control, let n = Int(key), (1...4).contains(n) {
                    self.activeChalkIndex = n - 1
                    var attrs = tv.typingAttributes
                    attrs[.foregroundColor] = chalkColors[n - 1]
                    attrs[chalkColorKey] = n - 1
                    tv.typingAttributes = attrs
                    tv.insertionPointColor = chalkColors[n - 1]
                    let sel = tv.selectedRange()
                    if sel.length > 0, let storage = tv.textStorage {
                        storage.beginEditing()
                        storage.addAttribute(chalkColorKey, value: n - 1, range: sel)
                        storage.endEditing()
                        self.isApplyingAttributes = true
                        self.applyInlineFormatting(tv)
                        self.isApplyingAttributes = false
                        self.saveContent(from: tv)
                    }
                    return nil
                }
                if flags == [.command, .shift] {
                    if event.keyCode == 26 { // kVK_ANSI_7
                        self.insertOrRemoveLineMarker("- ", on: tv)
                        return nil
                    }
                    if key == "l" {
                        self.insertOrRemoveLineMarker("○ ", on: tv)
                        return nil
                    }
                    if key == "u" {
                        self.toggleCheckbox(on: tv)
                        return nil
                    }
                }
                return event
            }
        }

        func installClickMonitor() {
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self = self, let tv = self.textView else { return event }
                guard event.clickCount == 1,
                      event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
                      tv.window == event.window else { return event }

                let viewPoint = tv.convert(event.locationInWindow, from: nil)
                guard tv.bounds.contains(viewPoint) else { return event }

                let containerPoint = NSPoint(x: viewPoint.x - tv.textContainerOrigin.x,
                                             y: viewPoint.y - tv.textContainerOrigin.y)
                guard let lm = tv.layoutManager, let tc = tv.textContainer else { return event }

                let idx = lm.characterIndex(for: containerPoint, in: tc,
                                            fractionOfDistanceBetweenInsertionPoints: nil)
                let s = tv.string as NSString
                guard idx < s.length else { return event }

                let ch = s.substring(with: NSRange(location: idx, length: 1))
                if ch == "○" || ch == "●" {
                    let replacement = ch == "○" ? "●" : "○"
                    let saved = tv.selectedRange()
                    tv.insertText(replacement, replacementRange: NSRange(location: idx, length: 1))
                    tv.setSelectedRange(saved)
                    return nil
                }

                return event
            }
        }

        // MARK: - NSTextViewDelegate

        func textDidChange(_ notification: Notification) {
            guard !isApplyingAttributes, let tv = notification.object as? NSTextView else { return }
            saveContent(from: tv)
            isApplyingAttributes = true
            applyInlineFormatting(tv)
            isApplyingAttributes = false
        }

        func textView(_ textView: NSTextView,
                      shouldChangeTextIn range: NSRange,
                      replacementString: String?) -> Bool {
            guard let str = replacementString, str == " ", range.length == 0 else { return true }
            let s = textView.string as NSString
            let loc = range.location
            guard loc > 0 else { return true }
            let lineStart = s.lineRange(for: NSRange(location: loc, length: 0)).location

            let prevChar = s.substring(with: NSRange(location: loc - 1, length: 1))
            if prevChar == "*" {
                let before = s.substring(with: NSRange(location: lineStart,
                                                       length: (loc - 1) - lineStart))
                if before.allSatisfy({ $0 == " " || $0 == "\t" }) {
                    textView.insertText("- ", replacementRange: NSRange(location: loc - 1, length: 1))
                    return false
                }
            }

            if loc >= 2 {
                let prev2 = s.substring(with: NSRange(location: loc - 2, length: 2))
                if prev2 == "[]" {
                    let before = s.substring(with: NSRange(location: lineStart,
                                                           length: (loc - 2) - lineStart))
                    if before.allSatisfy({ $0 == " " || $0 == "\t" }) {
                        textView.insertText("○ ", replacementRange: NSRange(location: loc - 2, length: 2))
                        return false
                    }
                }
            }

            return true
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSText.insertNewline(_:)):
                return handleBulletNewline(textView)
            case #selector(NSResponder.insertTab(_:)):
                return handleIndent(textView)
            case #selector(NSResponder.insertBacktab(_:)):
                return handleOutdent(textView)
            default:
                return false
            }
        }

        // MARK: - Bullets / numbering

        private func handleBulletNewline(_ tv: NSTextView) -> Bool {
            let sel = tv.selectedRange()
            let s = tv.string as NSString
            let lineStart = s.lineRange(for: NSRange(location: sel.location, length: 0)).location

            var indentEnd = lineStart
            while indentEnd < s.length {
                let c = s.character(at: indentEnd)
                if c == 0x09 || c == 0x20 { indentEnd += 1 } else { break }
            }
            let indent = s.substring(with: NSRange(location: lineStart,
                                                   length: indentEnd - lineStart))

            var markerLen = 0
            var nextContinuation = ""

            if indentEnd + 2 <= sel.location {
                let first2 = s.substring(with: NSRange(location: indentEnd, length: 2))
                if first2 == "• " || first2 == "- " || first2 == "* " {
                    markerLen = 2
                    nextContinuation = "\n\(indent)- "
                } else if first2 == "○ " || first2 == "● " {
                    markerLen = 2
                    nextContinuation = "\n\(indent)○ "
                }
            }

            if markerLen == 0 {
                var i = indentEnd
                while i < sel.location, isAsciiDigit(s.character(at: i)) { i += 1 }
                let digitCount = i - indentEnd
                if digitCount > 0, i + 2 <= sel.location,
                   s.substring(with: NSRange(location: i, length: 2)) == ". ",
                   let n = Int(s.substring(with: NSRange(location: indentEnd, length: digitCount))) {
                    markerLen = digitCount + 2
                    nextContinuation = "\n\(indent)\(n + 1). "
                }
            }

            guard markerLen > 0 else { return false }

            let markerEnd = indentEnd + markerLen
            let contentRange = NSRange(location: markerEnd, length: sel.location - markerEnd)
            let content = s.substring(with: contentRange).trimmingCharacters(in: .whitespaces)
            if content.isEmpty {
                let stripRange = NSRange(location: lineStart, length: sel.location - lineStart)
                tv.insertText("", replacementRange: stripRange)
            } else {
                tv.insertText(nextContinuation, replacementRange: sel)
            }
            return true
        }

        private func handleIndent(_ tv: NSTextView) -> Bool {
            let sel = tv.selectedRange()
            let s = tv.string as NSString
            let lineStart = s.lineRange(for: NSRange(location: sel.location, length: 0)).location
            guard isListLine(s, lineStart: lineStart) else { return false }
            tv.insertText("\t", replacementRange: NSRange(location: lineStart, length: 0))
            return true
        }

        private func handleOutdent(_ tv: NSTextView) -> Bool {
            let sel = tv.selectedRange()
            let s = tv.string as NSString
            let lineStart = s.lineRange(for: NSRange(location: sel.location, length: 0)).location
            guard lineStart < s.length else { return false }
            let first = s.character(at: lineStart)
            if first == 0x09 {
                tv.insertText("", replacementRange: NSRange(location: lineStart, length: 1))
                return true
            }
            return false
        }

        private func isListLine(_ s: NSString, lineStart: Int) -> Bool {
            var i = lineStart
            while i < s.length {
                let c = s.character(at: i)
                if c == 0x09 || c == 0x20 { i += 1 } else { break }
            }
            guard i + 2 <= s.length else { return false }
            let two = s.substring(with: NSRange(location: i, length: 2))
            if two == "• " || two == "- " || two == "○ " || two == "● " { return true }
            var j = i
            while j < s.length, isAsciiDigit(s.character(at: j)) { j += 1 }
            if j > i, j + 2 <= s.length,
               s.substring(with: NSRange(location: j, length: 2)) == ". " {
                return true
            }
            return false
        }

        private func isAsciiDigit(_ c: unichar) -> Bool { c >= 0x30 && c <= 0x39 }

        // MARK: - Strikethrough toggle

        func toggleStrikethrough(on tv: NSTextView) {
            let range = tv.selectedRange()
            let s = tv.string as NSString

            if range.length == 0 {
                tv.insertText("~~~~", replacementRange: range)
                tv.setSelectedRange(NSRange(location: range.location + 2, length: 0))
                return
            }

            let selected = s.substring(with: range)
            if selected.hasPrefix("~~"), selected.hasSuffix("~~"), selected.count >= 4 {
                let inner = String(selected.dropFirst(2).dropLast(2))
                tv.insertText(inner, replacementRange: range)
                tv.setSelectedRange(NSRange(location: range.location, length: (inner as NSString).length))
            } else {
                let wrapped = "~~\(selected)~~"
                tv.insertText(wrapped, replacementRange: range)
                tv.setSelectedRange(NSRange(location: range.location, length: (wrapped as NSString).length))
            }
        }

        func toggleInlineWrap(_ wrapper: String, on tv: NSTextView) {
            let range = tv.selectedRange()
            let s = tv.string as NSString
            let wLen = (wrapper as NSString).length

            if range.length == 0 {
                let doubled = "\(wrapper)\(wrapper)"
                tv.insertText(doubled, replacementRange: range)
                tv.setSelectedRange(NSRange(location: range.location + wLen, length: 0))
                return
            }

            let selected = s.substring(with: range)
            if selected.hasPrefix(wrapper), selected.hasSuffix(wrapper),
               (selected as NSString).length >= wLen * 2 {
                let inner = String(selected.dropFirst(wLen).dropLast(wLen))
                tv.insertText(inner, replacementRange: range)
                tv.setSelectedRange(NSRange(location: range.location, length: (inner as NSString).length))
            } else {
                let wrapped = "\(wrapper)\(selected)\(wrapper)"
                tv.insertText(wrapped, replacementRange: range)
                tv.setSelectedRange(NSRange(location: range.location, length: (wrapped as NSString).length))
            }
        }

        func insertOrRemoveLineMarker(_ marker: String, on tv: NSTextView) {
            let sel = tv.selectedRange()
            let s = tv.string as NSString
            let lineRange = s.lineRange(for: NSRange(location: sel.location, length: 0))

            var contentIdx = lineRange.location
            while contentIdx < NSMaxRange(lineRange) {
                let c = s.character(at: contentIdx)
                if c == 0x09 || c == 0x20 { contentIdx += 1 } else { break }
            }
            let indent = s.substring(with: NSRange(location: lineRange.location,
                                                   length: contentIdx - lineRange.location))
            let allMarkers = ["• ", "○ ", "● ", "- "]

            for existing in allMarkers {
                let existingLen = (existing as NSString).length
                if contentIdx + existingLen <= NSMaxRange(lineRange),
                   s.substring(with: NSRange(location: contentIdx, length: existingLen)) == existing {
                    if existing == marker {
                        tv.insertText("", replacementRange: NSRange(location: contentIdx, length: existingLen))
                    } else {
                        tv.insertText(marker, replacementRange: NSRange(location: contentIdx, length: existingLen))
                    }
                    return
                }
            }

            tv.insertText("\(indent)\(marker)", replacementRange: NSRange(location: lineRange.location,
                                                                          length: contentIdx - lineRange.location))
        }

        func toggleCheckbox(on tv: NSTextView) {
            let sel = tv.selectedRange()
            let s = tv.string as NSString
            let lineRange = s.lineRange(for: NSRange(location: sel.location, length: 0))

            var contentIdx = lineRange.location
            while contentIdx < NSMaxRange(lineRange) {
                let c = s.character(at: contentIdx)
                if c == 0x09 || c == 0x20 { contentIdx += 1 } else { break }
            }

            if contentIdx < NSMaxRange(lineRange) {
                let ch = s.substring(with: NSRange(location: contentIdx, length: 1))
                if ch == "○" {
                    tv.insertText("●", replacementRange: NSRange(location: contentIdx, length: 1))
                    return
                } else if ch == "●" {
                    tv.insertText("○", replacementRange: NSRange(location: contentIdx, length: 1))
                    return
                }
            }
        }

        // MARK: - Inline formatting (strike + code + hidden markers)

        fileprivate func applyInlineFormatting(_ tv: NSTextView) {
            guard let storage = tv.textStorage, let lm = tv.layoutManager else { return }
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.font, value: defaultFont, range: full)
            storage.removeAttribute(.strikethroughStyle, range: full)

            var colorPos = 0
            while colorPos < storage.length {
                var effectiveRange = NSRange()
                let idx = storage.attribute(chalkColorKey, at: colorPos, effectiveRange: &effectiveRange) as? Int ?? 0
                let color = chalkColors[min(idx, chalkColors.count - 1)]
                storage.addAttribute(.foregroundColor, value: color, range: effectiveRange)
                colorPos = NSMaxRange(effectiveRange)
            }

            let ns = storage.string as NSString
            let len = ns.length

            var codeRanges: [NSRange] = []
            var strikeRanges: [NSRange] = []
            var boldRanges: [NSRange] = []
            var italicRanges: [NSRange] = []
            var hiddenRanges: [NSRange] = []

            var tripleStart = -1
            var singleStart = -1
            var strikeStart = -1
            var boldStart = -1
            var italicStart = -1
            var i = 0

            while i < len {
                let c = ns.character(at: i)

                if tripleStart >= 0 {
                    if c == 0x60, i + 2 < len,
                       ns.character(at: i + 1) == 0x60, ns.character(at: i + 2) == 0x60 {
                        codeRanges.append(NSRange(location: tripleStart, length: (i + 3) - tripleStart))
                        hiddenRanges.append(NSRange(location: tripleStart, length: 3))
                        hiddenRanges.append(NSRange(location: i, length: 3))
                        tripleStart = -1
                        i += 3
                        continue
                    }
                    i += 1
                    continue
                }

                if c == 0x60, i + 2 < len,
                   ns.character(at: i + 1) == 0x60, ns.character(at: i + 2) == 0x60,
                   singleStart < 0, strikeStart < 0 {
                    tripleStart = i
                    i += 3
                    continue
                }

                if singleStart >= 0 {
                    if c == 0x60 {
                        codeRanges.append(NSRange(location: singleStart, length: (i + 1) - singleStart))
                        hiddenRanges.append(NSRange(location: singleStart, length: 1))
                        hiddenRanges.append(NSRange(location: i, length: 1))
                        singleStart = -1
                        i += 1
                        continue
                    }
                    if c == 0x0A { singleStart = -1 }
                    i += 1
                    continue
                }

                if c == 0x60, strikeStart < 0, boldStart < 0, italicStart < 0 {
                    singleStart = i
                    i += 1
                    continue
                }

                if c == 0x0A {
                    strikeStart = -1
                    boldStart = -1
                    italicStart = -1
                    i += 1
                    continue
                }

                if c == 0x7E, i + 1 < len, ns.character(at: i + 1) == 0x7E {
                    if strikeStart >= 0 {
                        strikeRanges.append(NSRange(location: strikeStart, length: (i + 2) - strikeStart))
                        hiddenRanges.append(NSRange(location: strikeStart, length: 2))
                        hiddenRanges.append(NSRange(location: i, length: 2))
                        strikeStart = -1
                    } else {
                        strikeStart = i
                    }
                    i += 2
                    continue
                }

                if c == 0x2A, i + 1 < len, ns.character(at: i + 1) == 0x2A {
                    if boldStart >= 0 {
                        boldRanges.append(NSRange(location: boldStart, length: (i + 2) - boldStart))
                        hiddenRanges.append(NSRange(location: boldStart, length: 2))
                        hiddenRanges.append(NSRange(location: i, length: 2))
                        boldStart = -1
                    } else {
                        boldStart = i
                    }
                    i += 2
                    continue
                }

                if c == 0x2A {
                    if italicStart >= 0 {
                        italicRanges.append(NSRange(location: italicStart, length: (i + 1) - italicStart))
                        hiddenRanges.append(NSRange(location: italicStart, length: 1))
                        hiddenRanges.append(NSRange(location: i, length: 1))
                        italicStart = -1
                    } else if i + 1 < len, ns.character(at: i + 1) != 0x20 {
                        italicStart = i
                    }
                    i += 1
                    continue
                }

                i += 1
            }

            for r in codeRanges {
                storage.addAttribute(.font, value: monoFont, range: r)
                storage.addAttribute(.foregroundColor, value: codeTextColor, range: r)
            }
            for r in strikeRanges {
                storage.addAttribute(.strikethroughStyle,
                                     value: NSUnderlineStyle.single.rawValue,
                                     range: r)
                storage.addAttribute(.foregroundColor, value: dimTextColor, range: r)
            }
            for r in boldRanges {
                storage.addAttribute(.font, value: boldFont, range: r)
            }
            for r in italicRanges {
                storage.addAttribute(.font, value: italicFont, range: r)
            }

            storage.addAttribute(.paragraphStyle, value: NSParagraphStyle.default, range: full)

            var linePos = 0
            while linePos < len {
                let lineRange = ns.lineRange(for: NSRange(location: linePos, length: 0))

                var depth = 0
                var contentIdx = lineRange.location
                while contentIdx < NSMaxRange(lineRange) {
                    let c = ns.character(at: contentIdx)
                    if c == 0x09 { depth += 1; contentIdx += 1 }
                    else if c == 0x20 { contentIdx += 1 }
                    else { break }
                }

                let remaining = NSMaxRange(lineRange) - contentIdx

                // Headings: # , ## , ###
                var headingLevel = 0
                var hIdx = contentIdx
                while hIdx < NSMaxRange(lineRange), ns.character(at: hIdx) == 0x23 {
                    headingLevel += 1
                    hIdx += 1
                }
                if headingLevel > 0, headingLevel <= 3,
                   hIdx < NSMaxRange(lineRange), ns.character(at: hIdx) == 0x20 {
                    var textEnd = NSMaxRange(lineRange)
                    if textEnd > 0, textEnd <= len, ns.character(at: textEnd - 1) == 0x0A {
                        textEnd -= 1
                    }
                    let textRange = NSRange(location: hIdx + 1, length: textEnd - (hIdx + 1))
                    if textRange.length > 0 {
                        storage.addAttribute(.font, value: headingFonts[headingLevel - 1], range: textRange)
                    }
                    hiddenRanges.append(NSRange(location: contentIdx, length: headingLevel + 1))
                    linePos = NSMaxRange(lineRange)
                    if linePos <= lineRange.location { break }
                    continue
                }

                // Blockquote / comment: >
                if remaining >= 2, ns.character(at: contentIdx) == 0x3E,
                   ns.character(at: contentIdx + 1) == 0x20 {
                    var textEnd = NSMaxRange(lineRange)
                    if textEnd > 0, textEnd <= len, ns.character(at: textEnd - 1) == 0x0A {
                        textEnd -= 1
                    }
                    if textEnd > contentIdx {
                        storage.addAttribute(.foregroundColor, value: commentTextColor,
                                             range: NSRange(location: contentIdx, length: textEnd - contentIdx))
                    }
                    hiddenRanges.append(NSRange(location: contentIdx, length: 2))
                    linePos = NSMaxRange(lineRange)
                    if linePos <= lineRange.location { break }
                    continue
                }

                var isList = false
                var isChecked = false
                var markerEnd = contentIdx

                if remaining >= 2 {
                    let marker = ns.substring(with: NSRange(location: contentIdx, length: 2))
                    if marker == "• " || marker == "- " {
                        isList = true
                        markerEnd = contentIdx + 2
                    } else if marker == "○ " {
                        isList = true
                        markerEnd = contentIdx + 2
                    } else if marker == "● " {
                        isList = true
                        isChecked = true
                        markerEnd = contentIdx + 2
                    }
                }

                if !isList {
                    var j = contentIdx
                    while j < NSMaxRange(lineRange), j < len, isAsciiDigit(ns.character(at: j)) { j += 1 }
                    if j > contentIdx, j + 2 <= NSMaxRange(lineRange),
                       ns.substring(with: NSRange(location: j, length: 2)) == ". " {
                        isList = true
                        markerEnd = j + 2
                    }
                }

                if isList {
                    let para = NSMutableParagraphStyle()
                    para.defaultTabInterval = 28.0
                    para.headIndent = CGFloat(depth) * 28.0 + 20.0
                    storage.addAttribute(.paragraphStyle, value: para, range: lineRange)

                    let markerLen = markerEnd - contentIdx
                    if markerLen > 0 {
                        storage.addAttribute(.foregroundColor, value: dimTextColor,
                                             range: NSRange(location: contentIdx, length: markerLen))
                    }

                    if isChecked {
                        var styledEnd = NSMaxRange(lineRange)
                        if styledEnd > 0, styledEnd <= len, ns.character(at: styledEnd - 1) == 0x0A {
                            styledEnd -= 1
                        }
                        let dimLen = styledEnd - contentIdx
                        if dimLen > 0 {
                            storage.addAttribute(.foregroundColor, value: dimTextColor,
                                                 range: NSRange(location: contentIdx, length: dimLen))
                        }
                        let textLen = styledEnd - markerEnd
                        if textLen > 0 {
                            storage.addAttribute(.strikethroughStyle,
                                                 value: NSUnderlineStyle.single.rawValue,
                                                 range: NSRange(location: markerEnd, length: textLen))
                        }
                    }
                }

                let next = NSMaxRange(lineRange)
                if next <= linePos { break }
                linePos = next
            }

            storage.endEditing()

            layoutDelegate?.hiddenRanges = hiddenRanges
            lm.invalidateGlyphs(forCharacterRange: full, changeInLength: 0, actualCharacterRange: nil)
            if let tc = tv.textContainer { lm.ensureLayout(for: tc) }
        }
    }
}

final class HiddenGlyphLayoutDelegate: NSObject, NSLayoutManagerDelegate {
    var hiddenRanges: [NSRange] = []

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes charIndexes: UnsafePointer<Int>,
                       font aFont: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        var modified = [NSLayoutManager.GlyphProperty](repeating: .null, count: glyphRange.length)
        for i in 0..<glyphRange.length {
            let charIdx = charIndexes[i]
            let hidden = hiddenRanges.contains { NSLocationInRange(charIdx, $0) }
            modified[i] = hidden ? .null : props[i]
        }
        modified.withUnsafeBufferPointer { buf in
            layoutManager.setGlyphs(glyphs,
                                    properties: buf.baseAddress!,
                                    characterIndexes: charIndexes,
                                    font: aFont,
                                    forGlyphRange: glyphRange)
        }
        return glyphRange.length
    }
}

// MARK: - Canvas view

final class CanvasView: NSView {
    var strokes: [Stroke] = []
    var activeColorIndex = 0
    var onStrokesChanged: (() -> Void)?

    private var currentStroke: Stroke?
    private var isErasing = false
    private var cursorPosition: CGPoint = .zero
    private var showCursor = false
    private let strokeWidth: CGFloat = 2.5
    private let penRadius: CGFloat = 4.0
    private let eraserRadius: CGFloat = 10.0

    private static let invisibleCursor: NSCursor = {
        let img = NSImage(size: NSSize(width: 1, height: 1))
        return NSCursor(image: img, hotSpot: .zero)
    }()

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self
        ))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: Self.invisibleCursor)
    }

    override func mouseEntered(with event: NSEvent) {
        showCursor = true
        Self.invisibleCursor.set()
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        showCursor = false
        NSCursor.arrow.set()
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        cursorPosition = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        cursorPosition = point

        if isErasing {
            eraseStrokesNear(point)
        } else {
            currentStroke = Stroke(points: [point], colorIndex: activeColorIndex)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        cursorPosition = point

        if isErasing {
            eraseStrokesNear(point)
        } else {
            currentStroke?.points.append(point)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if !isErasing, let stroke = currentStroke, stroke.points.count >= 2 {
            strokes.append(stroke)
        }
        currentStroke = nil
        onStrokesChanged?()
        needsDisplay = true
    }

    override func flagsChanged(with event: NSEvent) {
        isErasing = event.modifierFlags.contains(.shift)
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for stroke in strokes { drawStroke(stroke) }
        if let current = currentStroke { drawStroke(current) }
        if showCursor { drawCursor() }
    }

    private func drawStroke(_ stroke: Stroke) {
        guard stroke.points.count >= 2 else { return }
        chalkColors[min(stroke.colorIndex, chalkColors.count - 1)].setStroke()

        let pts = stroke.points
        let path = NSBezierPath()
        path.lineWidth = strokeWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        path.move(to: pts[0])
        if pts.count == 2 {
            path.line(to: pts[1])
        } else {
            var mid = CGPoint(x: (pts[0].x + pts[1].x) / 2,
                              y: (pts[0].y + pts[1].y) / 2)
            path.line(to: mid)
            for i in 1..<pts.count - 1 {
                let next = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2,
                                   y: (pts[i].y + pts[i + 1].y) / 2)
                path.curve(to: next, controlPoint1: pts[i], controlPoint2: pts[i])
                mid = next
            }
            path.line(to: pts.last!)
        }
        path.stroke()
    }

    private func drawCursor() {
        let radius = isErasing ? eraserRadius : penRadius
        let color = isErasing
            ? NSColor.white.withAlphaComponent(0.5)
            : chalkColors[min(activeColorIndex, chalkColors.count - 1)]
        color.setStroke()

        let rect = NSRect(x: cursorPosition.x - radius, y: cursorPosition.y - radius,
                          width: radius * 2, height: radius * 2)
        let circle = NSBezierPath(ovalIn: rect)
        circle.lineWidth = 1.5
        circle.stroke()
    }

    private func eraseStrokesNear(_ point: CGPoint) {
        let threshold: CGFloat = 12.0
        let before = strokes.count
        strokes.removeAll { stroke in
            stroke.points.contains { p in
                hypot(p.x - point.x, p.y - point.y) < threshold
            }
        }
        if strokes.count != before { onStrokesChanged?() }
    }
}

// MARK: - Canvas NSViewRepresentable

struct NativeCanvasView: NSViewRepresentable {
    let tabID: UUID

    func makeCoordinator() -> CanvasCoordinator { CanvasCoordinator() }

    func makeNSView(context: Context) -> CanvasView {
        let canvas = CanvasView(frame: .zero)
        canvas.autoresizingMask = [.width, .height]
        context.coordinator.canvasView = canvas
        context.coordinator.currentTabID = tabID
        context.coordinator.loadStrokes(into: canvas)
        context.coordinator.installKeyMonitor()

        let coordinator = context.coordinator
        canvas.onStrokesChanged = { [weak coordinator] in
            coordinator?.saveStrokes()
        }
        return canvas
    }

    func updateNSView(_ nsView: CanvasView, context: Context) {
        if context.coordinator.currentTabID != tabID {
            context.coordinator.saveStrokes()
            context.coordinator.currentTabID = tabID
            context.coordinator.loadStrokes(into: nsView)
        }
    }

    final class CanvasCoordinator {
        weak var canvasView: CanvasView?
        var currentTabID: UUID?
        private var monitor: Any?

        deinit {
            if let m = monitor { NSEvent.removeMonitor(m) }
        }

        func loadStrokes(into canvas: CanvasView) {
            guard let id = currentTabID else { return }
            let url = TabStore.strokesURL(for: id)
            if let data = try? Data(contentsOf: url),
               let strokes = try? JSONDecoder().decode([Stroke].self, from: data) {
                canvas.strokes = strokes
            } else {
                canvas.strokes = []
            }
            canvas.needsDisplay = true
        }

        func saveStrokes() {
            guard let id = currentTabID, let canvas = canvasView else { return }
            let url = TabStore.strokesURL(for: id)
            if canvas.strokes.isEmpty {
                try? FileManager.default.removeItem(at: url)
            } else if let data = try? JSONEncoder().encode(canvas.strokes) {
                try? data.write(to: url, options: .atomic)
            }
        }

        func installKeyMonitor() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self = self, let canvas = self.canvasView,
                      canvas.window?.firstResponder === canvas else { return event }
                let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
                let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

                if flags == .control, let n = Int(key), (1...4).contains(n) {
                    canvas.activeColorIndex = n - 1
                    canvas.needsDisplay = true
                    return nil
                }
                if flags == .command, key == "z" {
                    if !canvas.strokes.isEmpty {
                        canvas.strokes.removeLast()
                        canvas.needsDisplay = true
                        self.saveStrokes()
                    }
                    return nil
                }
                return event
            }
        }
    }
}
