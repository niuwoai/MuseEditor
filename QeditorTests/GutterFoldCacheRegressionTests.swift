import AppKit
import Testing
@testable import Qeditor

@MainActor
@Suite(.serialized)
struct GutterFoldCacheRegressionTests {
    @Test("gutter indexing preserves LF-only UTF-16 line boundaries")
    func lineBoundaries() {
        let cases: [(source: String, lines: [Int])] = [
            ("", [1]),
            ("a", [1, 1]),
            ("a\n", [1, 1, 1]),
            ("\n", [1, 1]),
            ("\n\n", [1, 2, 2]),
            ("a\nb", [1, 1, 2, 2]),
            ("a\r\nb\r", [1, 1, 1, 2, 2, 2]),
            ("a\rb", [1, 1, 1, 1]),
            ("😀\n中\ne\u{301}\n", [1, 1, 1, 2, 2, 3, 3, 3, 3]),
        ]
        let textView = NSTextView(frame: .zero)
        let scrollView = NSScrollView(frame: .zero)
        let ruler = LineNumberRulerView(scrollView: scrollView, textView: textView)

        for testCase in cases {
            textView.string = testCase.source
            NotificationCenter.default.post(name: NSText.didChangeNotification, object: textView)
            #expect(testCase.lines.count == testCase.source.utf16.count + 1)
            for (offset, expectedLine) in testCase.lines.enumerated() {
                #expect(ruler.lineNumber(at: offset) == expectedLine)
                // A second query exercises the warm index as well.
                #expect(ruler.lineNumber(at: offset) == expectedLine)
            }
            #expect(ruler.lineNumber(at: -1) == 1)
            #expect(ruler.lineNumber(at: Int.max) == testCase.lines.last)
        }

        // Chunk boundaries, a surrogate split across chunks, and CRLF must
        // still count only LF and visit every UTF-16 unit once.
        let chunk = 16_384
        let boundary = String(repeating: "a", count: chunk - 1) + "\n" + "b\r\nc"
        let splitPair = String(repeating: "a", count: chunk - 1) + "\u{1F600}\n"
        for source in [boundary, splitPair] {
            textView.string = source
            NotificationCenter.default.post(name: NSText.didChangeNotification, object: textView)
            let units = Array(source.utf16)
            var expected = 1
            for (offset, unit) in units.enumerated() {
                #expect(ruler.lineNumber(at: offset) == expected)
                if unit == 10, offset + 1 < units.count {
                    expected += 1
                }
            }
            #expect(ruler.lineNumber(at: units.count) == expected)
        }
    }

    @Test("equal-length edits invalidate moved LF offsets through text notifications")
    func equalLengthLineReplacement() {
        let textView = NSTextView(frame: .zero)
        let scrollView = NSScrollView(frame: .zero)
        let ruler = LineNumberRulerView(scrollView: scrollView, textView: textView)
        textView.string = "ab\ncd"
        #expect(ruler.lineNumber(at: 2) == 1)
        #expect(ruler.lineNumber(at: 3) == 2)
        let oldThickness = ruler.requiredThickness

        textView.string = "a\nbcd"
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: textView)
        #expect(ruler.lineNumber(at: 2) == 2)
        #expect(ruler.lineNumber(at: 3) == 2)
        #expect(ruler.requiredThickness == oldThickness)

        textView.string = "abcde"
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: textView)
        #expect(ruler.lineNumber(at: 3) == 1)
    }

    @Test("equal-length LF edits refresh gutter width only at digit boundaries")
    func widthBoundary() {
        let textView = NSTextView(frame: .zero)
        let scrollView = NSScrollView(frame: .zero)
        let ruler = LineNumberRulerView(scrollView: scrollView, textView: textView)
        let ninetyNineLines = String(repeating: "\n", count: 98) + "xx"
        let hundredLines = String(repeating: "\n", count: 99) + "x"
        #expect(ninetyNineLines.utf16.count == hundredLines.utf16.count)
        textView.string = ninetyNineLines
        ruler.invalidateRuleThickness()
        let narrowThickness = ruler.requiredThickness
        #expect(!ruler.thicknessNeedsRefresh())

        textView.string = hundredLines
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: textView)
        #expect(ruler.thicknessNeedsRefresh())
        #expect(ruler.requiredThickness > narrowThickness)
        ruler.invalidateRuleThickness()
        #expect(!ruler.thicknessNeedsRefresh())

        // A final LF does not add an indexed line or another gutter digit.
        textView.string = String(repeating: "\n", count: 99)
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: textView)
        #expect(ruler.lineNumber(at: textView.string.utf16.count) == 99)
        #expect(ruler.thicknessNeedsRefresh())
        #expect(ruler.requiredThickness == narrowThickness)
    }

    @Test("start-line lookup preserves first eligible guide and follows LSP updates")
    func lspGuideUpdates() {
        let textView = QeditorTextView(frame: .zero)
        let short = ScopeGuide(startLine: 1, endLine: 2, column: 0, depth: 0)
        let first = ScopeGuide(startLine: 1, endLine: 4, column: 2, depth: 1)
        let duplicate = ScopeGuide(startLine: 1, endLine: 6, column: 0, depth: 0)
        let other = ScopeGuide(startLine: 3, endLine: 5, column: 0, depth: 0)
        textView.languageServiceFoldingIsAuthoritative = true
        textView.languageServiceFoldingGuides = [short, first, duplicate, other]
        #expect(textView.foldableGuides() == [first, duplicate, other])
        #expect(textView.foldableGuide(startingAt: 1) == first)
        #expect(textView.foldableGuide(startingAt: 3) == other)
        #expect(textView.foldableGuide(startingAt: 2) == nil)

        // Lookup before array access must rebuild rather than consult the old map.
        textView.languageServiceFoldingGuides = [duplicate, first]
        #expect(textView.foldableGuide(startingAt: 1) == duplicate)
        #expect(textView.foldableGuide(startingAt: 3) == nil)
        #expect(textView.foldableGuides() == [duplicate, first])

        textView.languageServiceFoldingGuides = [short]
        #expect(textView.foldableGuide(startingAt: 1) == nil)
        #expect(textView.foldableGuides().isEmpty)
        textView.languageServiceFoldingGuides = []
        #expect(textView.foldableGuide(startingAt: 1) == nil)
    }

    @Test("start-line lookup refreshes on language, authority, and explicit text invalidation")
    func fallbackInvalidation() throws {
        let textView = QeditorTextView(frame: .zero)
        textView.string = "[a]\nx=1\ny=2\nz=3\n"
        textView.scopeGuideLanguage = .toml
        let localGuide = try #require(textView.foldableGuides().first)
        #expect(textView.foldableGuide(startingAt: localGuide.startLine) == localGuide)

        textView.scopeGuideLanguage = .env
        #expect(textView.foldableGuide(startingAt: localGuide.startLine) == nil)
        #expect(textView.foldableGuides().isEmpty)
        textView.scopeGuideLanguage = .toml
        #expect(textView.foldableGuide(startingAt: localGuide.startLine) == localGuide)
        textView.scopeGuideLanguage = nil
        #expect(textView.foldableGuide(startingAt: localGuide.startLine) == nil)
        textView.scopeGuideLanguage = .toml

        // A completed, empty LSP result must suppress the nonempty fallback.
        textView.languageServiceFoldingIsAuthoritative = true
        #expect(textView.foldableGuide(startingAt: localGuide.startLine) == nil)
        #expect(textView.foldableGuides().isEmpty)
        let serverGuide = ScopeGuide(startLine: 2, endLine: 4, column: 0, depth: 0)
        textView.languageServiceFoldingGuides = [serverGuide]
        #expect(textView.foldableGuide(startingAt: 2) == serverGuide)
        textView.languageServiceFoldingIsAuthoritative = false
        #expect(textView.foldableGuide(startingAt: 2) == nil)
        #expect(textView.foldableGuide(startingAt: localGuide.startLine) == localGuide)

        // Match the coordinator's explicit text-change invalidation contract.
        let previousLength = textView.string.utf16.count
        textView.string = "abc\nx=1\ny=2\nz=3\n"
        #expect(textView.string.utf16.count == previousLength)
        textView.invalidateFoldableGuidesCache()
        #expect(textView.foldableGuide(startingAt: localGuide.startLine) == nil)
        #expect(textView.foldableGuides().isEmpty)
    }

    @Test("gutter drawing and clicks use the same first guide for duplicate headers")
    func drawingAndClickSelection() throws {
        let storage = NSTextStorage(string: "header\none\ntwo\nthree\nfour\nfive")
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 500, height: 500))
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        let textView = QeditorTextView(
            frame: NSRect(x: 0, y: 0, width: 500, height: 500),
            textContainer: container
        )
        textView.font = NSFont.monospacedSystemFont(ofSize: 16, weight: .regular)
        textView.textContainerInset = NSSize(width: 12, height: 8)
        let first = ScopeGuide(startLine: 1, endLine: 4, column: 2, depth: 1)
        let duplicate = ScopeGuide(startLine: 1, endLine: 6, column: 0, depth: 0)
        textView.languageServiceFoldingIsAuthoritative = true
        textView.languageServiceFoldingGuides = [first, duplicate]

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        scrollView.documentView = textView
        let ruler = LineNumberRulerView(scrollView: scrollView, textView: textView)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        ruler.ruleThickness = ruler.requiredThickness
        let window = NSWindow(
            contentRect: scrollView.frame,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = scrollView
        scrollView.tile()
        window.contentView?.layoutSubtreeIfNeeded()
        layoutManager.ensureLayout(for: container)

        let image = NSImage(size: ruler.bounds.size)
        image.lockFocus()
        ruler.drawHashMarksAndLabels(in: ruler.bounds)
        image.unlockFocus()
        let drawnGuide = try #require(textView.foldableGuide(startingAt: 1))
        #expect(drawnGuide == first)

        let headerRect = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        var point = ruler.convert(NSPoint(
            x: textView.textContainerOrigin.x,
            y: textView.textContainerOrigin.y + headerRect.midY
        ), from: textView)
        point.x = 10
        let event = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: ruler.convert(point, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        ruler.mouseDown(with: event)
        #expect(textView.isFolded(drawnGuide))
        #expect(!textView.isFolded(duplicate))
        textView.toggleFold(at: 1)
        #expect(!textView.isFolded(drawnGuide))
    }
}
