//
//  EditorMarkdownTypography.swift
//  Qeditor
//
//  Typography choices shared by the Markdown preview and the editor
//  settings pane. Symbol names are kept as-is from the original WillDeep
//  transcript renderer so the preview code stays untouched.
//

import AppKit
import SwiftUI

struct EditorChatFontChoice: Identifiable, CaseIterable, Equatable {
    enum Kind {
        case system
        case rounded
        case serif
        case monospaced
        case menlo
    }

    let id: String
    let displayName: String
    let kind: Kind

    static var system: EditorChatFontChoice {
        EditorChatFontChoice(id: "system", displayName: L10n.Settings.agentFontSystem, kind: .system)
    }

    static var rounded: EditorChatFontChoice {
        EditorChatFontChoice(id: "rounded", displayName: L10n.Settings.agentFontRounded, kind: .rounded)
    }

    static var serif: EditorChatFontChoice {
        EditorChatFontChoice(id: "serif", displayName: L10n.Settings.agentFontSerif, kind: .serif)
    }

    static var monospaced: EditorChatFontChoice {
        EditorChatFontChoice(id: "monospaced", displayName: L10n.Settings.agentFontMonospaced, kind: .monospaced)
    }

    static var menlo: EditorChatFontChoice {
        EditorChatFontChoice(id: "menlo", displayName: "Menlo", kind: .menlo)
    }

    static var allCases: [EditorChatFontChoice] {
        [.system, .rounded, .serif, .monospaced, .menlo]
    }

    static func byID(_ id: String) -> EditorChatFontChoice? {
        allCases.first { $0.id == id }
    }

    func nsFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let font: NSFont
        switch kind {
        case .system:
            font = NSFont.systemFont(ofSize: size, weight: weight)
        case .rounded:
            let descriptor = NSFont.systemFont(ofSize: size, weight: weight)
                .fontDescriptor.withDesign(.rounded)
            font = descriptor.flatMap { NSFont(descriptor: $0, size: size) }
                ?? NSFont.systemFont(ofSize: size, weight: weight)
        case .serif:
            let descriptor = NSFont.systemFont(ofSize: size, weight: weight)
                .fontDescriptor.withDesign(.serif)
            font = descriptor.flatMap { NSFont(descriptor: $0, size: size) }
                ?? NSFont.systemFont(ofSize: size, weight: weight)
        case .monospaced:
            font = NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        case .menlo:
            font = NSFont(name: "Menlo-Regular", size: size)
                ?? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        }
        return font.withEditorCJKCascade()
    }

    func swiftUIFont(size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(nsFont(size: size, weight: weight))
    }
}

enum EditorChatTypography {
    static func lineSpacing(fontSize: CGFloat, lineHeightMultiple: CGFloat) -> CGFloat {
        max(0, fontSize * (lineHeightMultiple - 1))
    }

    static func lineHeight(fontSize: CGFloat, lineHeightMultiple: CGFloat) -> CGFloat {
        fontSize + lineSpacing(fontSize: fontSize, lineHeightMultiple: lineHeightMultiple)
    }
}


/// Markdown 预览的排版默认值与取值范围。原先住在 AgentSettingsStore 里，
/// Agent 模式移除后只剩预览这一个消费者，就地收敛到这里。
enum MarkdownTypographyDefaults {
    static let fontIDDefault = "system"
    static let baseFontSizeMin: CGFloat = 11
    static let baseFontSizeMax: CGFloat = 20
    static let baseFontSizeDefault: CGFloat = 15
    static let lineHeightMultipleMin: CGFloat = 1.2
    static let lineHeightMultipleMax: CGFloat = 2.0
    static let lineHeightMultipleDefault: CGFloat = 1.5

    static func clampBaseFontSize(_ size: CGFloat) -> CGFloat {
        max(baseFontSizeMin, min(baseFontSizeMax, size))
    }

    static func clampLineHeightMultiple(_ multiple: CGFloat) -> CGFloat {
        max(lineHeightMultipleMin, min(lineHeightMultipleMax, multiple))
    }
}
