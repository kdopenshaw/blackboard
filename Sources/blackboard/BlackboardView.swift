import SwiftUI
import AppKit

struct BlackboardView: View {
    var body: some View {
        NativeTextView()
            .background(Color.clear)
    }
}

private struct NativeTextView: NSViewRepresentable {
    static let fileURL: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("blackboard.txt")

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
        textView.isAutomaticSpellingCorrectionEnabled = true
        textView.isAutomaticTextReplacementEnabled = true
        textView.isAutomaticLinkDetectionEnabled = true
        textView.isAutomaticDataDetectionEnabled = true
        textView.isContinuousSpellCheckingEnabled = true
        textView.isGrammarCheckingEnabled = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.usesAdaptiveColorMappingForDarkAppearance = false

        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = NSSize(width: 16, height: 16)

        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let textColor = NSColor(white: 0.9, alpha: 1.0)
        textView.font = font
        textView.textColor = textColor
        textView.insertionPointColor = textColor
        textView.typingAttributes = [.font: font, .foregroundColor: textColor]
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor.white.withAlphaComponent(0.25),
            .foregroundColor: textColor
        ]

        if let existing = try? String(contentsOf: Self.fileURL, encoding: .utf8) {
            textView.string = existing
        } else {
            try? "".write(to: Self.fileURL, atomically: true, encoding: .utf8)
        }

        if let storage = textView.textStorage {
            let range = NSRange(location: 0, length: storage.length)
            storage.addAttribute(.foregroundColor, value: textColor, range: range)
            storage.addAttribute(.font, value: font, range: range)
        }

        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}

    final class Coordinator: NSObject, NSTextViewDelegate {
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            try? tv.string.write(to: NativeTextView.fileURL, atomically: true, encoding: .utf8)
        }
    }
}
