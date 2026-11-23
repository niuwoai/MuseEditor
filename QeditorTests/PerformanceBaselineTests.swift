import AppKit
import SwiftUI
import XCTest
@testable import Qeditor

/// Opt-in, optimized, process-local measurements. No real files or LSP processes.
@MainActor
final class PerformanceBaselineTests: XCTestCase {
    private static let warmupCount = 2
    private static let sampleCount = 9
    private static let fixtureSizes = [100, 1_000, 5_000]
    private static let viewportBudget = 16_000
    private var completedCases = 0

    private struct Fixture {
        let text: String
        let blocks: Int
        let utf16Count: Int
        let lineCount: Int

        init(blocks: Int) {
            self.blocks = blocks
            text = (0..<blocks).map {
                "func example\($0)() -> Int {\n    let value = \($0)\n    return value\n}\n"
            }.joined()
            utf16Count = text.utf16.count
            lineCount = blocks * 4 + 1
        }
    }

    private struct SampleRecord: Encodable {
        let id: String
        let input_utf16: Int
        let input_lines: Int
        let samples_ms: [Double]
        let checksum: Int
    }

    private final class TextBinding {
        var text: String
        init(_ text: String) { self.text = text }
    }

    func testPerformanceBaseline() throws {
        guard ProcessInfo.processInfo.environment["QEDITOR_PERFORMANCE_BASELINE"] == "1" else {
            throw XCTSkip("Run with the QeditorPerformance Release scheme")
        }
#if DEBUG
        XCTFail("Performance baseline requires an optimized Release build")
        return
#else
        continueAfterFailure = false
        XCTAssertNotNil(ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"])
        XCTAssertFalse(QeditorPreferences.defaults === UserDefaults.standard)
        for size in Self.fixtureSizes {
            let fixture = Fixture(blocks: size)
            try measureTextProcessing(fixture)
            try measureTextSystem(fixture)
            try measureLanguageData(fixture)
        }
        XCTAssertEqual(completedCases, Self.fixtureSizes.count * 16)
        print("QEDITOR_PERF_COMPLETE {\"case_count\":\(completedCases)}")
#endif
    }

    private func measureCase(
        _ name: String,
        fixture: Fixture,
        prepare: () -> Void = {},
        validate: () -> Void = {},
        operation: () -> Int
    ) throws {
        var samples: [Double] = []
        var checksum = 0
        for iteration in 0..<(Self.warmupCount + Self.sampleCount) {
            // Setup and autoreleased temporary lifetime are outside the timed operation.
            let result: (Double, Int) = autoreleasepool {
                prepare()
                let start = DispatchTime.now().uptimeNanoseconds
                let value = operation()
                let end = DispatchTime.now().uptimeNanoseconds
                validate()
                return (Double(end - start) / 1_000_000, value)
            }
            if iteration >= Self.warmupCount {
                samples.append(result.0)
                checksum &+= result.1
            }
        }
        XCTAssertEqual(samples.count, Self.sampleCount)
        XCTAssertTrue(samples.allSatisfy { $0.isFinite && $0 >= 0 })
        let record = SampleRecord(
            id: "\(name)/\(fixture.blocks)-blocks",
            input_utf16: fixture.utf16Count,
            input_lines: fixture.lineCount,
            samples_ms: samples,
            checksum: checksum
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode(record), as: UTF8.self)
        print("QEDITOR_PERF_RESULT \(json)")
        completedCases += 1
    }

    private func measureTextProcessing(_ fixture: Fixture) throws {
        let settings = EditorSettings.default
        let state = AppState(fileContent: fixture.text, editorSettings: settings)
        state.findQuery = ""
        try measureCase("find-empty-cache", fixture: fixture) {
            state.findMatchRanges.count
        }
        state.findQuery = "value"
        XCTAssertEqual(state.findMatchRanges.count, fixture.blocks * 2)
        try measureCase("find-hit-cache", fixture: fixture) {
            state.findMatchRanges.count
        }
        var useAlternateQuery = false
        try measureCase("find-query-change", fixture: fixture, prepare: {
            useAlternateQuery.toggle()
            state.findQuery = useAlternateQuery ? "example" : "return"
        }) {
            state.findMatchRanges.count
        }

        let font = settings.editorFont()
        let source = fixture.text as NSString
        let lastKeyword = source.range(of: "func", options: .backwards).location
        let lastNumber = source.range(of: "= \(fixture.blocks - 1)").location + 2
        var highlighted = NSAttributedString(string: "")
        let validateHighlight = {
            XCTAssertEqual(highlighted.length, fixture.utf16Count)
            XCTAssertEqual(highlighted.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                           EditorTheme.paper.keywordColor)
            XCTAssertEqual(highlighted.attribute(.foregroundColor, at: lastKeyword, effectiveRange: nil) as? NSColor,
                           EditorTheme.paper.keywordColor)
            XCTAssertEqual(highlighted.attribute(.foregroundColor, at: lastNumber, effectiveRange: nil) as? NSColor,
                           EditorTheme.paper.numberColor)
        }
        try measureCase("syntax-full-swift", fixture: fixture, validate: validateHighlight) {
            highlighted = SyntaxHighlighter.highlightSync(
                fixture.text, language: .swift, theme: .paper, font: font
            )
            return highlighted.length
        }
        let range = NSRange(
            location: max(0, fixture.utf16Count - Self.viewportBudget),
            length: min(fixture.utf16Count, Self.viewportBudget)
        )
        var computed: [SyntaxHighlighter.HighlightSpan] = []
        try measureCase("syntax-fixed-window-compute", fixture: fixture, validate: {
            XCTAssertFalse(computed.isEmpty)
            XCTAssertTrue(computed.allSatisfy { NSIntersectionRange($0.range, range) == $0.range })
            XCTAssertTrue(computed.contains {
                NSLocationInRange(lastKeyword, $0.range)
                    && ($0.attributes[.foregroundColor] as? NSColor) == EditorTheme.paper.keywordColor
            })
        }) {
            computed = SyntaxHighlighter.computeSpans(
                in: fixture.text, range: range, language: .swift, theme: .paper, font: font
            )
            return computed.count
        }
        let spans = SyntaxHighlighter.computeSpans(
            in: fixture.text, range: range, language: .swift, theme: .paper, font: font
        )
        let storage = NSTextStorage(string: fixture.text, attributes: [.font: font])
        try measureCase("syntax-fixed-window-apply", fixture: fixture, prepare: {
            storage.removeAttribute(.foregroundColor, range: range)
        }, validate: {
            XCTAssertEqual(storage.attribute(.foregroundColor, at: lastKeyword, effectiveRange: nil) as? NSColor,
                           EditorTheme.paper.keywordColor)
            XCTAssertEqual(storage.attribute(.foregroundColor, at: lastNumber, effectiveRange: nil) as? NSColor,
                           EditorTheme.paper.numberColor)
        }) {
            SyntaxHighlighter.applySpans(spans, to: storage, clearing: range, theme: .paper)
            return storage.length
        }
        try measureCase("local-fold-parse", fixture: fixture) {
            ScopeGuideCalculator.guides(in: fixture.text, language: .swift).count
        }
    }

    private func measureTextSystem(_ fixture: Fixture) throws {
        let settings = EditorSettings.default
        let font = settings.editorFont()
        let (textView, scrollView) = makeTextSystem(fixture.text, font: font)
        let ruler = LineNumberRulerView(scrollView: scrollView, textView: textView)
        ruler.font = font
        try measureCase("gutter-rebuild", fixture: fixture, prepare: {
            NotificationCenter.default.post(name: NSText.didChangeNotification, object: textView)
        }) {
            Int(ruler.requiredThickness * 100)
        }
        _ = ruler.requiredThickness
        try measureCase("gutter-cached", fixture: fixture) {
            Int(ruler.requiredThickness * 100)
        }
        textView.scopeGuideLanguage = .swift
        try measureCase("fold-cache-rebuild", fixture: fixture, prepare: {
            textView.invalidateFoldableGuidesCache()
        }) {
            textView.foldableGuides().count
        }
        try measureCase("fold-cache-hit", fixture: fixture) {
            textView.foldableGuides().count
        }

        let binding = TextBinding(fixture.text)
        let editor = EditorView(
            text: Binding(get: { binding.text }, set: { binding.text = $0 }),
            language: nil,
            settings: settings,
            activeTabID: nil
        )
        let coordinator = editor.makeCoordinator()
        textView.delegate = coordinator
        // Disable unrelated behavior for the plain-text immediate-input component case.
        textView.scopeGuideLanguage = nil
        textView.allowsUndo = false
        try measureCase("native-insert-tail-immediate", fixture: fixture, prepare: {
            textView.string = fixture.text
            binding.text = fixture.text
            textView.setSelectedRange(NSRange(location: fixture.utf16Count, length: 0))
        }) {
            textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            return binding.text.utf16.count
        }
        XCTAssertEqual(binding.text, fixture.text + "x")
        textView.delegate = nil
        textView.string = fixture.text
        binding.text = fixture.text
        // An offscreen text view has no window layout pass to grow its document frame.
        // Warm layout and establish the scrollable geometry outside navigation timing.
        prepareScrollableGeometry(textView, in: scrollView)
        XCTAssertGreaterThan(textView.bounds.height, scrollView.contentView.bounds.height)
        try measureCase("navigate-tail-warm-layout", fixture: fixture, prepare: {
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            scrollView.contentView.setBoundsOrigin(.zero)
        }) {
            coordinator.navigate(toLine: fixture.lineCount - 1, in: textView)
            return textView.selectedRange().location
        }
        XCTAssertEqual(textView.selectedRange().location, fixture.utf16Count - 2)
        XCTAssertGreaterThan(scrollView.contentView.bounds.origin.y, 0)
        XCTAssertGreaterThan(textView.layoutManager?.usedRect(for: textView.textContainer!).height ?? 0, 600)
        try measureTabRoundTrip(fixture, textView: textView, coordinator: coordinator)
        // Keep document and scroll view alive for all samples; no window or real document required.
        withExtendedLifetime(scrollView) {}
    }

    private func measureTabRoundTrip(
        _ fixture: Fixture,
        textView: QeditorTextView,
        coordinator: EditorView.Coordinator
    ) throws {
        let tabA = UUID()
        let tabB = UUID()
        let alternate = fixture.text.replacingOccurrences(of: "value", with: "other")
        // Give B a distinct saved viewport so returning to A must actually restore it.
        _ = coordinator.beginTabTransitionIfNeeded(to: tabB, in: textView)
        coordinator.applyText(alternate, to: textView)
        let scrollView = try XCTUnwrap(textView.enclosingScrollView)
        prepareScrollableGeometry(textView, in: scrollView)
        coordinator.navigate(toLine: 1, in: textView)
        _ = coordinator.beginTabTransitionIfNeeded(to: tabA, in: textView)
        coordinator.applyText(fixture.text, to: textView)
        prepareScrollableGeometry(textView, in: scrollView)
        coordinator.navigate(toLine: fixture.lineCount / 2, in: textView)
        let savedSelection = NSRange(location: fixture.utf16Count / 2, length: 0)
        textView.setSelectedRange(savedSelection)
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        let container = try XCTUnwrap(textView.textContainer)
        let topVisibleCharacter = {
            let glyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: container)
            return layoutManager.characterIndexForGlyph(at: glyphs.location)
        }
        let savedTopCharacter = topVisibleCharacter()
        XCTAssertGreaterThan(savedTopCharacter, 0)
        try measureCase("tab-round-trip-coordinator", fixture: fixture, validate: {
            XCTAssertEqual(textView.selectedRange(), savedSelection)
            XCTAssertEqual(textView.string, fixture.text)
            // Tab restoration aligns the saved top character's line, not its pixel offset.
            XCTAssertEqual(topVisibleCharacter(), savedTopCharacter)
            XCTAssertGreaterThan(scrollView.contentView.bounds.origin.y, 0)
        }) {
            _ = coordinator.beginTabTransitionIfNeeded(to: tabB, in: textView)
            coordinator.applyText(alternate, to: textView)
            coordinator.finishTabTransition(to: tabB, in: textView)
            _ = coordinator.beginTabTransitionIfNeeded(to: tabA, in: textView)
            coordinator.applyText(fixture.text, to: textView)
            coordinator.finishTabTransition(to: tabA, in: textView)
            return textView.string.utf16.count
        }
        XCTAssertEqual(textView.string, fixture.text)
    }

    private func measureLanguageData(_ fixture: Fixture) throws {
        let data = (0..<fixture.blocks).flatMap { index in
            [index == 0 ? 0 : 4, 0, 4, 0, 0]
        }
        let tokens = LSPSemanticTokens(resultId: nil, data: data)
        let legend = LSPSemanticTokensLegend(tokenTypes: ["keyword"], tokenModifiers: [])
        XCTAssertEqual(
            EditorSemanticTokenDecoder.spans(from: tokens, legend: legend, text: fixture.text).count,
            fixture.blocks
        )
        try measureCase("lsp-semantic-decode", fixture: fixture) {
            EditorSemanticTokenDecoder.spans(from: tokens, legend: legend, text: fixture.text).count
        }
        let ranges = (0..<fixture.blocks).map {
            LSPFoldingRange(startLine: $0 * 4, endLine: $0 * 4 + 3)
        }
        XCTAssertEqual(EditorFoldingRangeMapper.scopeGuides(from: ranges).count, fixture.blocks)
        try measureCase("lsp-fold-map-flat", fixture: fixture) {
            EditorFoldingRangeMapper.scopeGuides(from: ranges).count
        }
    }

    private func makeTextSystem(_ text: String, font: NSFont) -> (QeditorTextView, NSScrollView) {
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 800, height: 10_000_000))
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        let textView = QeditorTextView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 600), textContainer: container
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        container.widthTracksTextView = true
        container.heightTracksTextView = false
        textView.font = font
        textView.typingAttributes = [.font: font]
        textView.textContainerInset = NSSize(width: 12, height: 8)
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        prepareScrollableGeometry(textView, in: scrollView)
        return (textView, scrollView)
    }

    private func prepareScrollableGeometry(_ textView: QeditorTextView, in scrollView: NSScrollView) {
        scrollView.tile()
        scrollView.layoutSubtreeIfNeeded()
        let viewportSize = scrollView.contentSize
        textView.minSize = NSSize(width: 0, height: viewportSize.height)
        textView.setFrameSize(NSSize(width: viewportSize.width, height: textView.frame.height))
        guard let container = textView.textContainer,
              let layoutManager = textView.layoutManager else {
            XCTFail("Offscreen fixture requires a TextKit 1 layout manager and container")
            return
        }
        container.containerSize = NSSize(
            width: max(1, viewportSize.width), height: CGFloat.greatestFiniteMagnitude
        )
        layoutManager.ensureLayout(for: container)
        let documentHeight = ceil(layoutManager.usedRect(for: container).maxY)
            + textView.textContainerInset.height * 2
        // Explicitly supply the document extent normally established by AppKit's
        // window layout lifecycle; do not synthesize a navigation scroll offset.
        textView.setFrameSize(NSSize(
            width: viewportSize.width, height: max(viewportSize.height, documentHeight)
        ))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}
