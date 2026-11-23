import Foundation
import Testing
@testable import Qeditor

struct SemanticTokenDecoderRegressionTests {
    private let legend = LSPSemanticTokensLegend(
        tokenTypes: ["variable", "function"],
        tokenModifiers: ["declaration", "readonly", "static"]
    )

    @Test
    func sameLineTokensPreserveModifiersAndIDs() {
        let spans = compareWithReference([
            0, 0, 5, 0, 3,
            0, 6, 4, 1, 4,
            0, 5, 5, 0, -1
        ], text: "alpha beta gamma\n")
        #expect(spans.map(\.range) == [
            NSRange(location: 0, length: 5),
            NSRange(location: 6, length: 4),
            NSRange(location: 11, length: 5)
        ])
        #expect(spans.map(\.tokenType) == ["variable", "function", "variable"])
        #expect(spans.map(\.tokenModifiers) == [
            Set(["declaration", "readonly"]), Set(["static"]), Set<String>()
        ])
        #expect(spans.map(\.id) == [
            "0-5-variable-declaration.readonly", "6-4-function-static", "11-5-variable-"
        ])
    }

    @Test
    func mixedLineTerminatorsAndUTF16Offsets() {
        let text = "a\r\nbb\rc\n😀\u{2028}e\u{2029}f\u{0085}g\n"
        let spans = compareWithReference([
            0, 0, 1, 0, 0,
            1, 0, 2, 0, 0,
            1, 0, 1, 0, 0,
            1, 0, 2, 0, 0,
            1, 0, 1, 0, 0,
            1, 0, 1, 0, 0,
            1, 0, 1, 0, 0,
            1, 0, 1, 0, 0,
            1, 0, 1, 0, 0
        ], text: text)
        #expect(spans.map(\.range) == [
            NSRange(location: 0, length: 1), NSRange(location: 3, length: 2),
            NSRange(location: 6, length: 1), NSRange(location: 8, length: 2),
            NSRange(location: 11, length: 1), NSRange(location: 13, length: 1),
            NSRange(location: 15, length: 1)
        ])
    }

    @Test
    func unterminatedEOFRepeatsLastLine() {
        let spans = compareWithReference([
            1, 1, 1, 0, 0,
            1, 0, 1, 0, 0,
            7, 2, 1, 0, 0,
            -9, 0, 1, 0, 0
        ], text: "abc")
        #expect(spans.map(\.range) == [
            NSRange(location: 1, length: 1), NSRange(location: 0, length: 1),
            NSRange(location: 2, length: 1), NSRange(location: 0, length: 1)
        ])

        let multiline = compareWithReference([
            8, 1, 1, 0, 0,
            -7, 2, 1, 0, 0,
            -1, 0, 1, 0, 0
        ], text: "ab\r\ncde")
        #expect(multiline.map(\.range) == [
            NSRange(location: 5, length: 1), NSRange(location: 6, length: 1),
            NSRange(location: 0, length: 1)
        ])
    }

    @Test
    func emptyTextTrailingEmptyLinesAndInvalidLines() {
        let data = [
            0, 0, 1, 0, 0,
            1, 0, 1, 0, 0,
            1, 0, 1, 0, 0,
            3, 0, 1, 0, 0
        ]
        #expect(compareWithReference(data, text: "").isEmpty)
        for terminator in ["\n", "\r", "\r\n", "\u{2028}", "\u{2029}", "\u{0085}"] {
            let spans = compareWithReference(data, text: "a" + terminator)
            #expect(spans.map(\.range) == [NSRange(location: 0, length: 1)])
        }
        let blankLines = compareWithReference(data, text: "\n\n")
        #expect(blankLines.map(\.range) == [
            NSRange(location: 0, length: 1), NSRange(location: 1, length: 1)
        ])
        let negativeThenValid = compareWithReference([
            -1, 0, 1, 0, 0,
            1, 0, 1, 0, 0
        ], text: "a\n")
        #expect(negativeThenValid.map(\.range) == [NSRange(location: 0, length: 1)])
    }

    @Test
    func charactersClampToContentsButLengthsClampToWholeText() {
        let spans = compareWithReference([
            0, 999, 99, 0, 0,
            1, -50, 2, 0, 0,
            0, 100, 99, 0, 0
        ], text: "a\r\nb\n")
        #expect(spans.map(\.range) == [
            NSRange(location: 1, length: 4), NSRange(location: 3, length: 2),
            NSRange(location: 4, length: 1)
        ])
    }

    @Test
    func skippedLengthsAndInvalidTypesPreservePositionRules() {
        let spans = compareWithReference([
            1, 2, 0, 0, 0,
            1, 2, -1, 0, 0,
            0, 1, 1, 99, 0,
            0, 1, 1, 0, 0,
            1, 1, 1, -1, 0,
            0, 1, 1, 1, 0,
            -1, 0, 1, 0, 0
        ], text: "abcd\nwxyz\n")
        #expect(spans.map(\.range) == [
            NSRange(location: 2, length: 1), NSRange(location: 7, length: 1),
            NSRange(location: 0, length: 1)
        ])
    }

    @Test
    func incompleteTuplesAreIgnored() {
        let complete = [0, 1, 2, 0, 1]
        for tail in [[], [9], [9, 9], [9, 9, 9], [9, 9, 9, 9]] {
            let spans = compareWithReference(complete + tail, text: "abcd\n")
            #expect(spans.map(\.range) == [NSRange(location: 1, length: 2)])
            #expect(compareWithReference(tail, text: "abcd\n").isEmpty)
        }
    }

    @Test
    func differentialMatrixIncludesBacktrackingAndOutOfBoundsPositions() {
        let texts = [
            "", "abc", "abc\n", "\r\n", "a\r\nb\rc\nd",
            "😀x\u{2028}\u{2029}é\u{0085}z\n", "a\u{000B}b\u{000C}c\n"
        ]
        for text in texts {
            var data: [Int] = []
            var previousLine = 0
            // Nonnegative absolute lines keep the old EOF loop terminating,
            // while negative deltas exercise indexed lookups after forward scans.
            for line in [0, 3, 1, 7, 0, 2, 1, 12, 0] {
                for character in [-3, 0, 1, 2, 50] {
                    data += [line - previousLine, character, 3, 0, 7]
                    previousLine = line
                    data += [0, 1, 2, 1, 2]
                }
            }
            _ = compareWithReference(data + [0, 1, 2], text: text)
        }
    }

    @discardableResult
    private func compareWithReference(_ data: [Int], text: String) -> [EditorSemanticTokenSpan] {
        let tokens = LSPSemanticTokens(resultId: nil, data: data)
        let actual = EditorSemanticTokenDecoder.spans(from: tokens, legend: legend, text: text)
        #expect(actual == referenceSpans(from: tokens, text: text))
        return actual
    }

    // Keep the original decoder as an independent oracle: notably its call to
    // LSPPosition retains NSString's exact line and EOF semantics.
    private func referenceSpans(from tokens: LSPSemanticTokens, text: String) -> [EditorSemanticTokenSpan] {
        guard tokens.data.count >= 5 else { return [] }
        let nsText = text as NSString
        var result: [EditorSemanticTokenSpan] = []
        var line = 0
        var character = 0
        var index = 0
        while index + 4 < tokens.data.count {
            let deltaLine = tokens.data[index]
            let deltaStart = tokens.data[index + 1]
            let length = tokens.data[index + 2]
            let tokenTypeIndex = tokens.data[index + 3]
            let tokenModifierBits = tokens.data[index + 4]
            index += 5
            guard length > 0 else { continue }
            line += deltaLine
            character = deltaLine == 0 ? character + deltaStart : deltaStart
            guard tokenTypeIndex >= 0, tokenTypeIndex < legend.tokenTypes.count,
                  let location = LSPPosition(line: line, character: character).utf16Offset(in: text) else {
                continue
            }
            let safeLength = min(length, max(0, nsText.length - location))
            guard safeLength > 0 else { continue }
            var modifiers = Set<String>()
            if tokenModifierBits > 0 {
                for index in legend.tokenModifiers.indices where tokenModifierBits & (1 << index) != 0 {
                    modifiers.insert(legend.tokenModifiers[index])
                }
            }
            result.append(EditorSemanticTokenSpan(
                range: NSRange(location: location, length: safeLength),
                tokenType: legend.tokenTypes[tokenTypeIndex],
                tokenModifiers: modifiers
            ))
        }
        return result
    }
}
