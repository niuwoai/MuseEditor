import AppKit
import Foundation
import Testing
@testable import Qeditor

@MainActor
struct SyntaxHighlightPriorityTests {
    private let theme = EditorTheme.paper
    private var font: NSFont { EditorFontChoice.menlo.font(size: 13) }

    @Test("comments and strings retain priority over keywords and numbers")
    func commentsAndStringsKeepTheirColors() {
        let source = "// if 123\n/* let 456 */\nlet value = \"return 789\"\n"
        for rendered in renderBothPaths(source) {
            expectColor(theme.commentColor, on: "// if 123", in: rendered)
            expectColor(theme.commentColor, on: "/* let 456 */", in: rendered)
            expectColor(theme.stringColor, on: "\"return 789\"", in: rendered)
            expectColor(theme.keywordColor, on: "let value", length: 3, in: rendered)
        }
    }

    @Test("a partially overlapping lower priority match is skipped in its entirety")
    func partialConflictSkipsWholeMatch() {
        // The block comment wins first. The later string match covers both
        // unclaimed text and the comment, so neither end of it may be colored.
        let source = "\"prefix /* comment */ suffix\""
        for rendered in renderBothPaths(source) {
            expectColor(theme.commentColor, on: "/* comment */", in: rendered)
            expectColor(theme.foregroundColor, on: "\"prefix ", in: rendered)
            expectColor(theme.foregroundColor, on: " suffix\"", in: rendered)
        }
    }

    @Test("touching match boundaries do not count as overlaps")
    func adjacentMatchesRemainHighlighted() {
        let source = "/* comment */let\"if 12\"42"
        for rendered in renderBothPaths(source) {
            expectColor(theme.commentColor, on: "/* comment */", in: rendered)
            expectColor(theme.keywordColor, on: "let", in: rendered)
            expectColor(theme.stringColor, on: "\"if 12\"", in: rendered)
            expectColor(theme.numberColor, on: "42", in: rendered)
        }
    }

    @Test("UTF16 offsets preserve priority and CJK fonts after supplementary scalars")
    func unicodeOffsetsAndFallbackFonts() throws {
        let source = "😀 e\u{301} 𠀀\nlet value = \"中文 if 123\"\n// 日文 return 456\nlet count = 789\n"
        let rendered = renderBothPaths(source)
        // NSTextStorage fixes unsupported glyph fonts during edit processing;
        // compare both paths after the same AppKit normalization.
        let normalizedFull = NSTextStorage(attributedString: rendered[0])
        normalizedFull.fixAttributes(in: fullRange(of: source))
        expectSameAttributes(normalizedFull, rendered[1], in: fullRange(of: source))
        for result in rendered {
            expectColor(theme.stringColor, on: "\"中文 if 123\"", in: result)
            expectColor(theme.commentColor, on: "// 日文 return 456", in: result)
            expectColor(theme.numberColor, on: "789", in: result)
            let cjkLocation = (source as NSString).range(of: "中文").location
            let cjkFont = try #require(result.attribute(.font, at: cjkLocation, effectiveRange: nil) as? NSFont)
            #expect(cjkFont.fontName == "PingFangSC-Regular")
            let keywordLocation = (source as NSString).range(of: "let").location
            let keywordFont = result.attribute(.font, at: keywordLocation, effectiveRange: nil) as? NSFont
            #expect(keywordFont == font)
        }
    }

    @Test("a nonzero viewport agrees with full highlighting and retains semantic overlays")
    func viewportAndSemanticOverlaysAgree() throws {
        let prefix = "// 😀 prefix 123\n"
        let window = "let Value = \"中文 42\"\n/* return 9 */let count = 7\n"
        let source = prefix + window + "let outside = 3\n"
        let nsSource = source as NSString
        let windowRange = NSRange(location: (prefix as NSString).length, length: (window as NSString).length)
        let overlayRange = nsSource.range(of: "42")
        let outsideRange = nsSource.range(of: "outside")
        let tokens = [
            EditorSemanticTokenSpan(range: overlayRange, tokenType: "function", tokenModifiers: ["definition", "deprecated"]),
            EditorSemanticTokenSpan(range: nsSource.range(of: "Value"), tokenType: "unknown", tokenModifiers: []),
            EditorSemanticTokenSpan(range: outsideRange, tokenType: "function", tokenModifiers: [])
        ]
        let full = SyntaxHighlighter.highlightSync(
            source, language: .swift, theme: theme, font: font, semanticTokenSpans: tokens
        )
        let spans = SyntaxHighlighter.computeSpans(
            in: source, range: windowRange, language: .swift, theme: theme, font: font,
            semanticTokenSpans: tokens
        )
        #expect(!spans.contains { $0.range == outsideRange })
        #expect(spans.last?.range == overlayRange)
        let storage = makeStorage(source)
        SyntaxHighlighter.applySpans(spans, to: storage, clearing: windowRange, theme: theme)
        expectSameAttributes(full, storage, in: windowRange)
        for result in [full, storage] {
            expectColor(theme.headerColor, on: "42", in: result)
            expectColor(theme.typeNameColor, on: "Value", in: result)
            expectColor(theme.stringColor, on: "中文 ", in: result)
            expectColor(theme.commentColor, on: "/* return 9 */", in: result)
            let attributes = result.attributes(at: overlayRange.location, effectiveRange: nil)
            let overlayFont = try #require(attributes[.font] as? NSFont)
            #expect(overlayFont.fontDescriptor.symbolicTraits.contains(.bold))
            #expect(attributes[.strikethroughStyle] as? Int == NSUnderlineStyle.single.rawValue)
        }
        expectColor(theme.foregroundColor, on: "outside", in: storage)
    }

    @Test("in-place highlighting clears stale syntax attributes and retains editor overlays")
    func inPlaceHighlightingRetainsNonSyntaxAttributes() throws {
        let source = "let old = 1"
        let range = (source as NSString).range(of: "old")
        let tokens = [EditorSemanticTokenSpan(range: range, tokenType: "variable", tokenModifiers: ["definition", "deprecated"])]
        let initial = SyntaxHighlighter.highlightSync(
            source, language: .swift, theme: theme, font: font, semanticTokenSpans: tokens
        )
        let view = NSTextView(usingTextLayoutManager: false)
        let storage = try #require(view.textStorage)
        storage.setAttributedString(initial)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.4
        storage.addAttribute(.paragraphStyle, value: paragraph, range: fullRange(of: source))
        storage.addAttributes([
            .kern: 8,
            .backgroundColor: NSColor.systemYellow,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ], range: range)
        view.setSelectedRange(range)

        let updated = SyntaxHighlighter.highlightSync(source, language: .swift, theme: theme, font: font)
        SyntaxHighlighter.applyHighlightAttributes(updated, in: view)

        let attributes = storage.attributes(at: range.location, effectiveRange: nil)
        #expect(attributes[.font] as? NSFont == font)
        #expect(attributes[.foregroundColor] as? NSColor == theme.foregroundColor)
        #expect(attributes[.strikethroughStyle] == nil)
        #expect(attributes[.kern] as? Int == 8)
        #expect(attributes[.backgroundColor] as? NSColor == .systemYellow)
        #expect(attributes[.underlineStyle] as? Int == NSUnderlineStyle.single.rawValue)
        #expect(attributes[.paragraphStyle] as? NSParagraphStyle == paragraph)
        #expect(view.selectedRange() == range)
        #expect(view.string == source)
    }

    @Test("empty sources and empty or out of bounds windows produce no spans")
    func emptyRangesStayEmpty() {
        let empty = SyntaxHighlighter.highlightSync("", language: .swift, theme: theme, font: font)
        #expect(empty.length == 0)
        for range in [NSRange(location: 0, length: 0), NSRange(location: 2, length: 0), NSRange(location: 99, length: 4)] {
            #expect(SyntaxHighlighter.computeSpans(
                in: "let", range: range, language: .swift, theme: theme, font: font
            ).isEmpty)
        }
        #expect(SyntaxHighlighter.computeSpans(
            in: "", range: NSRange(location: 0, length: 1), language: .swift, theme: theme, font: font
        ).isEmpty)
    }

    private func renderBothPaths(_ source: String) -> [NSAttributedString] {
        let full = SyntaxHighlighter.highlightSync(source, language: .swift, theme: theme, font: font)
        let range = fullRange(of: source)
        let spans = SyntaxHighlighter.computeSpans(in: source, range: range, language: .swift, theme: theme, font: font)
        let storage = makeStorage(source)
        SyntaxHighlighter.applySpans(spans, to: storage, clearing: range, theme: theme)
        return [full, storage]
    }

    private func makeStorage(_ source: String) -> NSTextStorage {
        NSTextStorage(string: source, attributes: [.font: font, .foregroundColor: theme.foregroundColor])
    }

    private func fullRange(of source: String) -> NSRange {
        NSRange(location: 0, length: (source as NSString).length)
    }

    private func expectColor(_ color: NSColor, on text: String, length: Int? = nil, in result: NSAttributedString) {
        let range = (result.string as NSString).range(of: text)
        #expect(range.location != NSNotFound)
        guard range.location != NSNotFound else { return }
        for offset in range.location..<(range.location + (length ?? range.length)) {
            #expect(result.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor == color)
        }
    }

    private func expectSameAttributes(_ expected: NSAttributedString, _ actual: NSAttributedString, in range: NSRange) {
        #expect(expected.string == actual.string)
        for offset in range.location..<NSMaxRange(range) {
            let expectedAttributes = NSDictionary(dictionary: expected.attributes(at: offset, effectiveRange: nil))
            let actualAttributes = NSDictionary(dictionary: actual.attributes(at: offset, effectiveRange: nil))
            #expect(expectedAttributes.isEqual(actualAttributes))
        }
    }
}
