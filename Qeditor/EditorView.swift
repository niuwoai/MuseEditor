import AppKit
import SwiftUI

struct QeditorDocumentView: View {
    @Binding var document: QeditorDocument
    @EnvironmentObject private var preferences: EditorPreferences

    var body: some View {
        VStack(spacing: 0) {
            EditorTextView(text: $document.text, preferences: preferences)
            Divider()
            HStack(spacing: 14) {
                Text(document.encoding.title)
                Text(document.lineEnding.title)
                Spacer()
                Text(L10n.localOnly)
            }
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(height: 24)
        }
        .frame(minWidth: 560, minHeight: 360)
        .onAppear {
            preferences.applyAppearance()
            synchronizeSavePreferences()
        }
        .onChange(of: preferences.appearance) { _ in preferences.applyAppearance() }
        .onChange(of: preferences.trimsTrailingWhitespace) { _ in synchronizeSavePreferences() }
        .onChange(of: preferences.ensuresFinalNewline) { _ in synchronizeSavePreferences() }
    }

    private func synchronizeSavePreferences() {
        document.trimsTrailingWhitespace = preferences.trimsTrailingWhitespace
        document.ensuresFinalNewline = preferences.ensuresFinalNewline
    }
}

struct EditorTextView: NSViewRepresentable {
    @Binding var text: String
    let preferences: EditorPreferences

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = NSTextView(frame: .zero)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindPanel = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.string = text

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = !preferences.wordWrap
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.contentView.postsBoundsChangedNotifications = true

        context.coordinator.attach(to: textView, scrollView: scrollView)
        configure(textView, scrollView: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        if textView.string != text {
            let selection = textView.selectedRange()
            textView.string = text
            textView.setSelectedRange(NSRange(location: min(selection.location, text.utf16.count), length: 0))
        }
        configure(textView, scrollView: scrollView)
        context.coordinator.lineNumberView?.needsDisplay = true
    }

    private func configure(_ textView: NSTextView, scrollView: NSScrollView) {
        textView.font = preferences.editorFont
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor

        let paragraph = NSMutableParagraphStyle()
        let spaceWidth = preferences.editorFont.maximumAdvancement.width
        let tabWidth = max(spaceWidth, 1) * CGFloat(preferences.indentWidth)
        paragraph.defaultTabInterval = tabWidth
        paragraph.tabStops = []
        textView.defaultParagraphStyle = paragraph
        textView.typingAttributes[.paragraphStyle] = paragraph

        if preferences.wordWrap {
            textView.isHorizontallyResizable = false
            textView.textContainer?.widthTracksTextView = true
            textView.textContainer?.containerSize = NSSize(width: scrollView.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        } else {
            textView.isHorizontallyResizable = true
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }
        scrollView.hasHorizontalScroller = !preferences.wordWrap
        scrollView.hasVerticalRuler = preferences.showsLineNumbers
        scrollView.rulersVisible = preferences.showsLineNumbers
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: EditorTextView
        weak var textView: NSTextView?
        weak var lineNumberView: LineNumberRulerView?
        private var boundsObserver: NSObjectProtocol?

        init(parent: EditorTextView) {
            self.parent = parent
        }

        deinit {
            if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
        }

        func attach(to textView: NSTextView, scrollView: NSScrollView) {
            self.textView = textView
            let ruler = LineNumberRulerView(textView: textView)
            lineNumberView = ruler
            scrollView.verticalRulerView = ruler
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak ruler] _ in
                ruler?.needsDisplay = true
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            lineNumberView?.needsDisplay = true
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertTab(_:)), parent.preferences.insertsSpaces else {
                return false
            }
            textView.insertText(String(repeating: " ", count: parent.preferences.indentWidth), replacementRange: textView.selectedRange())
            return true
        }
    }
}

final class LineNumberRulerView: NSRulerView {
    private weak var textView: NSTextView?

    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 46
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        NSColor.windowBackgroundColor.setFill()
        rect.fill()

        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: textContainer)
        let text = textView.string as NSString
        var lineNumber = 1
        var index = 0
        while index < min(visibleGlyphRange.location, text.length) {
            index = NSMaxRange(text.lineRange(for: NSRange(location: index, length: 0)))
            lineNumber += 1
        }

        var glyphIndex = visibleGlyphRange.location
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        while glyphIndex < NSMaxRange(visibleGlyphRange), glyphIndex < layoutManager.numberOfGlyphs {
            let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
            let lineRange = text.lineRange(for: NSRange(location: characterIndex, length: 0))
            let glyphRange = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            var lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            lineRect.origin.y += textView.textContainerOrigin.y
            let label = String(lineNumber) as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(
                at: NSPoint(x: ruleThickness - size.width - 8, y: lineRect.minY + (lineRect.height - size.height) / 2),
                withAttributes: attributes
            )
            glyphIndex = max(NSMaxRange(glyphRange), glyphIndex + 1)
            lineNumber += 1
        }
    }
}
