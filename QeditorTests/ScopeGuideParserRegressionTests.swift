import Testing
@testable import Qeditor

@MainActor
struct ScopeGuideParserRegressionTests {
    @Test("nested braces retain complete sorting and Character columns")
    func nestedBraces() {
        let source = "{{\n\t😀中{\nvalue\n}\n}\n}\n"
        #expect(ScopeGuideCalculator.guides(in: source, language: .swift) == [
            ScopeGuide(startLine: 1, endLine: 6, column: 0, depth: 0),
            ScopeGuide(startLine: 1, endLine: 5, column: 1, depth: 1),
            ScopeGuide(startLine: 2, endLine: 4, column: 3, depth: 2)
        ])
    }

    @Test("escaped quotes and multiline block comments hide braces")
    func stringsAndBlockComments() {
        let source = [
            "root {",
            #"  let text = "\" } {"; let other = '}' ; let template = `{`"#,
            "  /* } {",
            " { } */ child {",
            " value",
            " }",
            "// }",
            "}",
            ""
        ].joined(separator: "\n")
        #expect(ScopeGuideCalculator.guides(in: source, language: .swift) == [
            ScopeGuide(startLine: 1, endLine: 8, column: 5, depth: 0),
            ScopeGuide(startLine: 4, endLine: 6, column: 14, depth: 1)
        ])
    }

    @Test("quote state resets each line while block comment state crosses lines")
    func quoteAndCommentState() {
        let source = "root {\n\"unterminated {\n child {\n }\n /* {\n }\n */\n}\n"
        #expect(ScopeGuideCalculator.guides(in: source, language: .javascript) == [
            ScopeGuide(startLine: 1, endLine: 8, column: 5, depth: 0),
            ScopeGuide(startLine: 3, endLine: 4, column: 7, depth: 1)
        ])
    }

    @Test("CSS and JSON retain their existing treatment of slash comments")
    func languageSpecificBraceComments() {
        let source = "// {\nvalue\n}\n"
        for language in [Language.css, .json] {
            #expect(ScopeGuideCalculator.guides(in: source, language: language) == [
                ScopeGuide(startLine: 1, endLine: 3, column: 3, depth: 0)
            ])
        }
        #expect(ScopeGuideCalculator.guides(in: source, language: .swift) == [])
    }

    @Test("Ruby tokens retain UTF16 columns and ignore quoted and commented end")
    func rubyBlocks() {
        let source = "😀中 class Outer\n\tdef run\n\t\titems.each do\n\t\t\tputs \"end\" # end\n\t\tend\n\tend\nend\n"
        #expect(ScopeGuideCalculator.guides(in: source, language: .ruby) == [
            ScopeGuide(startLine: 1, endLine: 7, column: 4, depth: 0),
            ScopeGuide(startLine: 2, endLine: 6, column: 1, depth: 1),
            ScopeGuide(startLine: 3, endLine: 5, column: 13, depth: 2)
        ])
        #expect(ScopeGuideCalculator.guides(in: "if ready end\nclass Unclosed\n", language: .ruby) == [])
    }

    @Test("all explicit end dispatches preserve opener and comment rules")
    func explicitEndLanguages() {
        let cases: [(Language, String)] = [
            (.lua, "function outer\n\tif ready -- end\nvalue\nend\nend\n"),
            (.elixir, "defmodule Outer\n\tif ready # end\nvalue\nend\nend\n"),
            (.shell, "if ready\n\twhile ready # fi\nvalue\ndone\nfi\n"),
            (.makefile, "define outer\n\tifdef READY # endif\nvalue\nendif\nendef\n"),
            (.sql, "begin\n\tcase value -- end\nvalue\nend\nend\n")
        ]
        let expected = [
            ScopeGuide(startLine: 1, endLine: 5, column: 0, depth: 0),
            ScopeGuide(startLine: 2, endLine: 4, column: 1, depth: 1)
        ]
        for (language, source) in cases {
            #expect(ScopeGuideCalculator.guides(in: source, language: language) == expected)
        }
    }

    @Test("Python indentation expands tabs and excludes trailing comments and blanks")
    func pythonIndentation() {
        let source = "class Outer:\n\tdef run():\n\t\tpass\n\t# ignored\n\tif ready:\n\t\tpass\n\n# trailing\n\n"
        #expect(ScopeGuideCalculator.guides(in: source, language: .python) == [
            ScopeGuide(startLine: 1, endLine: 6, column: 0, depth: 0),
            ScopeGuide(startLine: 2, endLine: 3, column: 4, depth: 1),
            ScopeGuide(startLine: 5, endLine: 6, column: 4, depth: 1)
        ])
    }

    @Test("YAML closes indentation blocks at the last meaningful line")
    func yamlIndentation() {
        let source = "root:\n\tchild:\n\t\tvalue: 中文\n\tother:\n\t\tvalue: 😀\nnext:\n  leaf: yes\n\n# trailing\n"
        #expect(ScopeGuideCalculator.guides(in: source, language: .yaml) == [
            ScopeGuide(startLine: 1, endLine: 5, column: 0, depth: 0),
            ScopeGuide(startLine: 2, endLine: 3, column: 4, depth: 1),
            ScopeGuide(startLine: 4, endLine: 5, column: 4, depth: 1),
            ScopeGuide(startLine: 6, endLine: 7, column: 0, depth: 0)
        ])
    }

    @Test("markup retains UTF16 columns across unicode lines, void and self closing tags")
    func markupOffsets() {
        let source = "😀中<ROOT><Child>\n\t<br><img/><leaf />\n\n\t</Child>\n</ROOT>\n"
        let expected = [
            ScopeGuide(startLine: 1, endLine: 5, column: 3, depth: 0),
            ScopeGuide(startLine: 1, endLine: 4, column: 9, depth: 1)
        ]
        for language in [Language.html, .xml] {
            #expect(ScopeGuideCalculator.guides(in: source, language: language) == expected)
        }
        let laterLine = "😀 first\n\t中文😀<node>\nvalue\n</node>"
        #expect(ScopeGuideCalculator.guides(in: laterLine, language: .xml) == [
            ScopeGuide(startLine: 2, endLine: 4, column: 5, depth: 0)
        ])
    }

    @Test("markup retains unmatched nesting behavior and line bounded matching")
    func markupBoundaries() {
        let source = "<outer>\n<inner>\n</outer>\n</inner>\n<unclosed>\n<tag\n attr='value'>\n</tag>\n"
        #expect(ScopeGuideCalculator.guides(in: source, language: .html) == [
            ScopeGuide(startLine: 1, endLine: 3, column: 0, depth: 0),
            ScopeGuide(startLine: 2, endLine: 4, column: 0, depth: 1)
        ])
    }

    @Test("Markdown heading hierarchy ignores blank tails and invalid headings")
    func markdownHeadings() {
        let source = "# First\nintro\n\t## Child\ntext\n###Not a heading\n\n# Second\nlast\n\n"
        #expect(ScopeGuideCalculator.guides(in: source, language: .markdown) == [
            ScopeGuide(startLine: 1, endLine: 5, column: 0, depth: 0),
            ScopeGuide(startLine: 3, endLine: 5, column: 0, depth: 1),
            ScopeGuide(startLine: 7, endLine: 8, column: 0, depth: 0)
        ])
    }

    @Test("section boundaries preserve intervening blank lines and tab columns")
    func sectionsAndFinalLines() {
        let source = "\t[first]\nvalue = 1\n\n[second]\nvalue = 2\n\n"
        let expected = [
            ScopeGuide(startLine: 1, endLine: 3, column: 4, depth: 0),
            ScopeGuide(startLine: 4, endLine: 5, column: 0, depth: 0)
        ]
        for language in [Language.toml, .ini, .terraform, .nix] {
            #expect(ScopeGuideCalculator.guides(in: source, language: language) == expected)
            #expect(ScopeGuideCalculator.guides(in: "[single]\nvalue = 1", language: language) == [
                ScopeGuide(startLine: 1, endLine: 2, column: 0, depth: 0)
            ])
            #expect(ScopeGuideCalculator.guides(in: "[empty]\n\n", language: language) == [])
        }
    }

    @Test("empty documents, same line blocks and optional trailing newlines stay stable")
    func emptyAndTrailingLines() {
        for language in Language.allCases {
            #expect(ScopeGuideCalculator.guides(in: "", language: language) == [])
            #expect(ScopeGuideCalculator.guides(in: "\n\t\n", language: language) == [])
        }
        #expect(ScopeGuideCalculator.guides(in: "{\n}\n", language: nil) == [])
        #expect(ScopeGuideCalculator.guides(in: "{}\n{", language: .swift) == [])
        for source in ["{\n}", "{\n}\n", "{\n}\n\n"] {
            #expect(ScopeGuideCalculator.guides(in: source, language: .swift) == [
                ScopeGuide(startLine: 1, endLine: 2, column: 0, depth: 0)
            ])
        }
        for language in [Language.env, .dockerfile, .diff, .nginx, .apache, .assembly] {
            #expect(ScopeGuideCalculator.guides(in: "{\n}\n", language: language) == [])
        }
    }

    @Test("ASCII brace scan matches the character sanitizer across comment and quote edges")
    func asciiBraceScanMatchesLegacySanitizer() {
        let cases = [
            "root {\n  child { value }\n}\n",
            "{ \"\\\" } {\" }\n",
            "/* {\n} */ {\n}\n",
            "// {\nvalue\n}\n",
            "css // {\n}\n",
            "`{` {\n}\n",
            "line {\r\n}\r\n",
            "a {\n\u{4E2D}\u{1F600} {\n}\n}\n",
            "{\n/* unterminated",
            "/* start\n*/ {\n}\n",
            "'\\n' {\n}\n",
            "{ /* } */ {\n} // {\n}\n"
        ]
        for language in [Language.swift, .javascript, .css, .json, .go, .rust] {
            for source in cases {
                #expect(ScopeGuideCalculator.guides(in: source, language: language) == legacyBraceGuides(in: source, language: language))
            }
        }
    }
}

private func legacyBraceGuides(in source: String, language: Language) -> [ScopeGuide] {
    var stack: [(line: Int, column: Int, depth: Int)] = []
    var guides: [ScopeGuide] = []
    var inBlockComment = false
    let supportsLineComment = language != .css && language != .json
    for (index, lineText) in source.components(separatedBy: "\n").enumerated() {
        let lineNumber = index + 1
        var output = ""
        var quote: Character?
        var escaped = false
        var cursor = lineText.startIndex
        while cursor < lineText.endIndex {
            if inBlockComment {
                if lineText[cursor...].hasPrefix("*/") {
                    inBlockComment = false
                    output.append("  ")
                    cursor = lineText.index(cursor, offsetBy: 2)
                } else {
                    output.append(" ")
                    cursor = lineText.index(after: cursor)
                }
                continue
            }
            let character = lineText[cursor]
            if let activeQuote = quote {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == activeQuote {
                    quote = nil
                }
                output.append(" ")
                cursor = lineText.index(after: cursor)
                continue
            }
            if lineText[cursor...].hasPrefix("/*") {
                inBlockComment = true
                output.append("  ")
                cursor = lineText.index(cursor, offsetBy: 2)
                continue
            }
            if supportsLineComment, lineText[cursor...].hasPrefix("//") {
                output.append(String(repeating: " ", count: lineText.distance(from: cursor, to: lineText.endIndex)))
                break
            }
            if character == "\"" || character == "'" || character == "`" {
                quote = character
                output.append(" ")
                cursor = lineText.index(after: cursor)
                continue
            }
            output.append(character)
            cursor = lineText.index(after: cursor)
        }
        for (column, character) in output.enumerated() {
            if character == "{" {
                stack.append((lineNumber, column, stack.count))
            } else if character == "}", let current = stack.popLast() {
                if lineNumber > current.line {
                    guides.append(ScopeGuide(startLine: current.line, endLine: lineNumber, column: current.column, depth: current.depth))
                }
            }
        }
    }
    return guides.sorted { lhs, rhs in
        lhs.startLine == rhs.startLine ? lhs.depth < rhs.depth : lhs.startLine < rhs.startLine
    }
}
