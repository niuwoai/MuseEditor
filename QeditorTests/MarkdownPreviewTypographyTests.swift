import AppKit
import Foundation
import Testing
@testable import Qeditor

@Suite
struct MarkdownPreviewTypographyTests {
    @Test("编辑器默认预览排版跟随系统字号")
    func editorDefaultValues() {
        let typography = MarkdownPreviewTypography.editorDefault

        #expect(typography.fontID == MarkdownTypographyDefaults.fontIDDefault)
        #expect(typography.baseFontSize == NSFont.systemFontSize)
        #expect(typography.tableFontSize == 12)
        #expect(abs(typography.headingSize(level: 4) - typography.headingBaseFontSize) < 0.001)
    }

    @Test("字体 ID 解析失败时回落到系统字体")
    func fontChoiceFallsBackToSystem() {
        let typography = MarkdownPreviewTypography(
            fontID: "missing-font",
            baseFontSize: 15,
            headingBaseFontSize: 15,
            tableFontSize: 12,
            lineHeightMultiple: 1.5
        )

        #expect(typography.fontChoice.id == EditorChatFontChoice.system.id)
    }

    @Test("排版默认值的夹取边界与持久化范围一致")
    func defaultsClampOutOfRangeValues() {
        #expect(
            MarkdownTypographyDefaults.clampBaseFontSize(200)
                == MarkdownTypographyDefaults.baseFontSizeMax
        )
        #expect(
            MarkdownTypographyDefaults.clampBaseFontSize(1)
                == MarkdownTypographyDefaults.baseFontSizeMin
        )
        #expect(
            MarkdownTypographyDefaults.clampLineHeightMultiple(10)
                == MarkdownTypographyDefaults.lineHeightMultipleMax
        )
        #expect(
            MarkdownTypographyDefaults.clampLineHeightMultiple(0.1)
                == MarkdownTypographyDefaults.lineHeightMultipleMin
        )
    }

    @Test("行距按字号与倍数换算")
    func lineSpacingDerivesFromMultiple() {
        let spacing = EditorChatTypography.lineSpacing(fontSize: 18, lineHeightMultiple: 1.75)
        #expect(abs(spacing - 13.5) < 0.001)
        #expect(EditorChatTypography.lineSpacing(fontSize: 18, lineHeightMultiple: 0.5) == 0)
    }
}
