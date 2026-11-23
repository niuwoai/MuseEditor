//
//  EditorViewAppKitSupport.swift
//  Qeditor
//
//  Created by Codex on 2026/6/16.
//

import AppKit

/// NSTextView 会在 `drawBackground` 之后绘制选区；直接在背景阶段画内联提示，提示就会
/// 被选区矩形盖住。透明子视图作为最后一层合成，既不参与文本布局，也不拦截鼠标事件。
private final class InlayHintOverlayView: NSView {
    weak var textView: QeditorTextView?

    init(textView: QeditorTextView) {
        self.textView = textView
        super.init(frame: textView.bounds)
        identifier = QeditorTextView.inlayHintOverlayIdentifier
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        textView?.drawInlayHints(in: dirtyRect)
    }
}

struct BracketPair {
    let opening: unichar
    let closing: unichar
    let isOpening: Bool

    init?(character: unichar) {
        switch character {
        case 40:
            self.opening = 40
            self.closing = 41
            self.isOpening = true
        case 41:
            self.opening = 40
            self.closing = 41
            self.isOpening = false
        case 91:
            self.opening = 91
            self.closing = 93
            self.isOpening = true
        case 93:
            self.opening = 91
            self.closing = 93
            self.isOpening = false
        case 123:
            self.opening = 123
            self.closing = 125
            self.isOpening = true
        case 125:
            self.opening = 123
            self.closing = 125
            self.isOpening = false
        default:
            return nil
        }
    }
}

final class QeditorTextView: NSTextView, NSTextStorageDelegate, NSLayoutManagerDelegate {
    static let inlayHintOverlayIdentifier = NSUserInterfaceItemIdentifier("Qeditor.InlayHintOverlay")

    /// TextKit's default baseline follows the paragraph line-height multiplier,
    /// which leaves most of the added leading above the glyphs. Center the
    /// configured font's typographic box inside the complete line fragment so
    /// text, the insertion point, and the current-line background share one
    /// vertical coordinate system.
    static func centeredBaselineOffset(for font: NSFont, lineFragmentHeight: CGFloat) -> CGFloat {
        let glyphHeight = font.ascender - font.descender
        return font.ascender + ((lineFragmentHeight - glyphHeight) / 2)
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        if isFoldedGlyphRange(glyphRange, layoutManager: layoutManager) {
            lineFragmentRect.pointee.size.height = 0
            lineFragmentUsedRect.pointee.size.height = 0
            lineFragmentUsedRect.pointee.size.width = 0
            baselineOffset.pointee = 0
            return true
        }

        if let font {
            baselineOffset.pointee = Self.centeredBaselineOffset(
                for: font,
                lineFragmentHeight: lineFragmentRect.pointee.height
            )
        }
        return true
    }

    private enum ShortcutKeyCode {
        static let leftArrow: UInt16 = 123
        static let rightArrow: UInt16 = 124
    }

    /// 选区只覆写背景色，前景色留给语法高亮。选区底色由每套主题显式指定
    /// （`EditorTheme.selectionBackgroundColor`），与正文底色只差一档，原本为这套
    /// 主题挑的代码配色在选区里依旧读得清。
    static func selectionTextAttributes(background: NSColor) -> [NSAttributedString.Key: Any] {
        [.backgroundColor: background]
    }

    /// 选中文字的背景色。默认取默认主题，真实值由 `applyAppearance` 按当前主题写入。
    var selectionBackgroundColor: NSColor = EditorTheme.paper.selectionBackgroundColor {
        didSet {
            guard oldValue != selectionBackgroundColor else { return }
            selectedTextAttributes = Self.selectionTextAttributes(background: selectionBackgroundColor)
        }
    }

    /// 当前行底色。同样默认取默认主题，真实值由 `applyAppearance` 写入。
    var currentLineColor: NSColor = EditorTheme.paper.currentLineBackgroundColor
    var foldedPlaceholderColor: NSColor = NSColor.secondaryLabelColor
    var foldedPlaceholderBackgroundColor: NSColor = NSColor.secondaryLabelColor.withAlphaComponent(0.12)
    var inlayHintForegroundColor: NSColor = EditorTheme.paper.inlayHintForegroundColor {
        didSet {
            guard oldValue != inlayHintForegroundColor else { return }
            invalidateInlayHintOverlay()
        }
    }
    var inlayHintBackgroundColor: NSColor = EditorTheme.paper.inlayHintBackgroundColor {
        didSet {
            guard oldValue != inlayHintBackgroundColor else { return }
            invalidateInlayHintOverlay()
        }
    }
    var showsCurrentLineHighlight = true
    var scopeGuideLanguage: Language?
    var inlayHintSpans: [EditorInlayHintSpan] = [] {
        didSet {
            guard oldValue != inlayHintSpans else { return }
            // 编辑导致的位移只是把 location 跟着文本挪了一格，kern 是字符属性、
            // 会自动跟着字符走，不需要（也不能）在 textStorage 回调里重排。
            guard !isShiftingInlayHints else {
                invalidateInlayHintOverlay()
                return
            }
            applyInlayHintSpacing()
            invalidateInlayHintOverlay()
        }
    }

    private lazy var inlayHintOverlayView = InlayHintOverlayView(textView: self)

    /// 上一轮是否真的往 textStorage 里写过 kern。没写过就不必清，
    /// 打字路径可以整段跳过。
    private var hasAppliedInlayHintSpacing = false

    /// 正在因编辑而平移 hint 位置。期间的 `inlayHintSpans` 赋值只重绘，不重排。
    private var isShiftingInlayHints = false
    var documentLinkSpans: [EditorDocumentLinkSpan] = []
    var languageServiceFoldingGuides: [ScopeGuide] = [] {
        didSet {
            guard oldValue != languageServiceFoldingGuides else { return }
            invalidateFoldableGuidesCache()
        }
    }
    var languageServiceFoldingIsAuthoritative = false {
        didSet {
            guard oldValue != languageServiceFoldingIsAuthoritative else { return }
            invalidateFoldableGuidesCache()
        }
    }
    var syntaxHighlightingSelection: SyntaxHighlightingSelection = .automatic
    var detectedLanguage: Language?
    var onSyntaxHighlightingChange: ((SyntaxHighlightingSelection) -> Void)?
    var onGoToDefinition: ((EditorDefinitionRequest) -> Void)?
    var onGoToDeclaration: ((EditorDeclarationRequest) -> Void)?
    var onGoToTypeDefinition: ((EditorTypeDefinitionRequest) -> Void)?
    var onGoToImplementation: ((EditorImplementationRequest) -> Void)?
    var onFindReferences: ((EditorReferenceRequest) -> Void)?
    var onShowCallHierarchy: ((EditorCallHierarchyRequest) -> Void)?
    var onRenameSymbol: ((EditorRenameRequest) -> Void)?
    var onFormatDocument: (() -> Void)?
    var onFormatSelection: ((EditorRangeFormattingRequest) -> Void)?
    var onShowHoverInfo: ((EditorHoverRequest) -> Void)?
    var onShowCompletions: ((EditorCompletionRequest) -> Void)?
    var onShowSignatureHelp: ((EditorSignatureHelpRequest) -> Void)?
    var onShowCodeActions: ((EditorCodeActionRequest) -> Void)?
    var onExpandSelection: ((EditorSelectionRangeRequest) -> Void)?
    var onOpenDocumentLink: ((EditorDocumentLinkSpan) -> Void)?
    private var foldedGuides: Set<ScopeGuide> = []
    private var lastCurrentLineHighlightRect: NSRect?

    /// Tracks whether the layout currently reflects `foldedGuides`. While this is
    /// `true`, caret moves and chrome refreshes can skip the expensive
    /// full-document glyph/layout invalidation entirely.
    private var foldLayoutIsClean = true

    /// Earliest character offset invalidated by the last fold update. When the
    /// fold set changes we re-invalidate from min(this, new earliest fold) so
    /// content that reappears after an unfold gets re-laid-out, while content
    /// above the fold is never touched.
    private var lastFoldInvalidationStart = 0

    /// Cached result of `foldableGuides()`. Fallback guide computation re-parses
    /// the entire document via `ScopeGuideCalculator`, and the line-number ruler
    /// asks for it on every redraw, so we memoize until the text, language, or
    /// language-server folding ranges change.
    private var cachedFoldableGuides: [ScopeGuide]?
    private var cachedFoldableGuidesByStartLine: [Int: ScopeGuide] = [:]
    private var cachedFoldableGuidesLanguage: Language?
    private var cachedFoldableGuidesUsedAuthoritativeLSP = false

    private enum SyntaxMenuToken {
        static let automatic = "__automatic"
        static let plainText = "__plain_text"
    }

    /// NSTextView inherits rich-text import and macOS writing assistance. Those
    /// defaults are useful for prose, but a code editor only needs plain source
    /// input; parsing pasted RTF/HTML and running text checking delays the first
    /// visible paint without contributing to syntax highlighting. Programmatic
    /// attributes on text storage remain available in plain-text editing mode.
    func configureCodeEditingBehavior() {
        isRichText = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        smartInsertDeleteEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticTextCompletionEnabled = false
        selectedTextAttributes = Self.selectionTextAttributes(background: selectionBackgroundColor)
        installInlayHintOverlayIfNeeded()
    }

    private func installInlayHintOverlayIfNeeded() {
        guard inlayHintOverlayView.superview == nil else { return }
        inlayHintOverlayView.frame = bounds
        addSubview(inlayHintOverlayView, positioned: .above, relativeTo: nil)
    }

    private func invalidateInlayHintOverlay() {
        installInlayHintOverlayIfNeeded()
        inlayHintOverlayView.needsDisplay = true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if let request = codeActionRequest(at: event) {
            if menu.items.isEmpty == false {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(title: L10n.EditorContextMenu.showCodeActions, action: #selector(showCodeActions(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if let request = hoverRequest(at: event) {
            if menu.items.isEmpty == false {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(title: L10n.EditorContextMenu.showHoverInfo, action: #selector(showHoverInfo(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if let request = completionRequest(at: event) {
            if menu.items.isEmpty == false {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(title: L10n.EditorContextMenu.showCompletions, action: #selector(showCompletions(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if let request = signatureHelpRequest(at: event) {
            if menu.items.isEmpty == false {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(title: L10n.EditorContextMenu.showSignatureHelp, action: #selector(showSignatureHelp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if let request = definitionRequest(at: event) {
            if menu.items.isEmpty == false {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(title: L10n.EditorContextMenu.goToDefinition, action: #selector(goToDefinition(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if let request = declarationRequest(at: event) {
            let item = NSMenuItem(title: L10n.EditorContextMenu.goToDeclaration, action: #selector(goToDeclaration(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if let request = typeDefinitionRequest(at: event) {
            let item = NSMenuItem(title: L10n.EditorContextMenu.goToTypeDefinition, action: #selector(goToTypeDefinition(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if let request = implementationRequest(at: event) {
            let item = NSMenuItem(title: L10n.EditorContextMenu.goToImplementation, action: #selector(goToImplementation(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if let request = referenceRequest(at: event) {
            if menu.items.isEmpty == false {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(title: L10n.EditorContextMenu.findReferences, action: #selector(findReferences(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if let request = callHierarchyRequest(at: event) {
            let item = NSMenuItem(title: L10n.EditorContextMenu.showCallHierarchy, action: #selector(showCallHierarchy(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if let request = renameRequest(at: event) {
            if menu.items.isEmpty == false {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(title: L10n.EditorContextMenu.renameSymbol, action: #selector(renameSymbol(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = request
            menu.addItem(item)
        }
        if supportsLanguageServerFormatting {
            if menu.items.isEmpty == false {
                menu.addItem(.separator())
            }
            if let request = rangeFormattingRequest() {
                let formatSelectionItem = NSMenuItem(title: L10n.EditorContextMenu.formatSelection, action: #selector(formatSelection(_:)), keyEquivalent: "")
                formatSelectionItem.target = self
                formatSelectionItem.representedObject = request
                menu.addItem(formatSelectionItem)
            }
            if let request = selectionRangeRequest(at: event) {
                let selectionItem = NSMenuItem(title: L10n.EditorContextMenu.expandSelection, action: #selector(expandSelection(_:)), keyEquivalent: "")
                selectionItem.target = self
                selectionItem.representedObject = request
                menu.addItem(selectionItem)
            }
            let item = NSMenuItem(title: L10n.EditorContextMenu.formatDocument, action: #selector(formatDocument(_:)), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        if menu.items.isEmpty == false {
            menu.addItem(.separator())
        }
        menu.addItem(syntaxHighlightingMenuItem())
        return menu
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            if let link = documentLink(at: event) {
                onOpenDocumentLink?(link)
                return
            }
            if let request = definitionRequest(at: event) {
                onGoToDefinition?(request)
                return
            }
        }
        super.mouseDown(with: event)
    }

    /// Mirrors the standard macOS plain-text editing convention: Command-left
    /// and Command-right move to the beginning and end of the current line.
    /// Route through TextKit's command dispatch rather than computing offsets
    /// ourselves so selections, writing direction, undo, and accessibility
    /// keep the native NSTextView behavior. Command-Shift extends selection.
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let extendsSelection = modifiers == [.command, .shift]
        let isCommandArrow = modifiers == .command || extendsSelection

        guard isCommandArrow else {
            super.keyDown(with: event)
            return
        }

        let command: Selector?
        switch event.keyCode {
        case ShortcutKeyCode.leftArrow:
            command = extendsSelection
                ? #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:))
                : #selector(NSResponder.moveToBeginningOfLine(_:))
        case ShortcutKeyCode.rightArrow:
            command = extendsSelection
                ? #selector(NSResponder.moveToEndOfLineAndModifySelection(_:))
                : #selector(NSResponder.moveToEndOfLine(_:))
        default:
            command = nil
        }

        guard let command else {
            super.keyDown(with: event)
            return
        }
        doCommand(by: command)
    }

    /// Always paste as plain text so external rich text (HTML / RTF /
    /// styled NSAttributedString from Notes, browsers, terminals etc.)
    /// can't drag its own font, paragraph style, or background color
    /// into the editor — see the screenshot where a pasted command came
    /// in with a wildly different font size. We pull `.string` off the
    /// pasteboard ourselves and feed it through `insertText:`, which
    /// triggers the same undo / textDidChange / syntax-highlight pass
    /// as typing those characters, so everything downstream behaves
    /// identically. Fall back to `pasteAsPlainText:` if for some reason
    /// no string representation is offered.
    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        if let plain = pasteboard.string(forType: .string), !plain.isEmpty {
            insertText(plain, replacementRange: selectedRange())
            return
        }
        pasteAsPlainText(sender)
    }

    @objc private func chooseSyntaxHighlighting(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }

        switch value {
        case SyntaxMenuToken.automatic:
            onSyntaxHighlightingChange?(.automatic)
        case SyntaxMenuToken.plainText:
            onSyntaxHighlightingChange?(.plainText)
        default:
            guard let language = Language(rawValue: value) else { return }
            onSyntaxHighlightingChange?(.language(language))
        }
    }

    @objc private func goToDefinition(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorDefinitionRequest else { return }
        onGoToDefinition?(request)
    }

    @objc private func goToDeclaration(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorDeclarationRequest else { return }
        onGoToDeclaration?(request)
    }

    @objc private func goToTypeDefinition(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorTypeDefinitionRequest else { return }
        onGoToTypeDefinition?(request)
    }

    @objc private func goToImplementation(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorImplementationRequest else { return }
        onGoToImplementation?(request)
    }

    @objc private func findReferences(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorReferenceRequest else { return }
        onFindReferences?(request)
    }

    @objc private func showCallHierarchy(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorCallHierarchyRequest else { return }
        onShowCallHierarchy?(request)
    }

    @objc private func renameSymbol(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorRenameRequest else { return }
        onRenameSymbol?(request)
    }

    @objc private func formatDocument(_ sender: NSMenuItem) {
        onFormatDocument?()
    }

    @objc private func formatSelection(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorRangeFormattingRequest else { return }
        onFormatSelection?(request)
    }

    @objc private func showHoverInfo(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorHoverRequest else { return }
        onShowHoverInfo?(request)
    }

    @objc private func showCompletions(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorCompletionRequest else { return }
        onShowCompletions?(request)
    }

    @objc private func showSignatureHelp(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorSignatureHelpRequest else { return }
        onShowSignatureHelp?(request)
    }

    @objc private func showCodeActions(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorCodeActionRequest else { return }
        onShowCodeActions?(request)
    }

    @objc private func expandSelection(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EditorSelectionRangeRequest else { return }
        onExpandSelection?(request)
    }

    private func definitionRequest(at event: NSEvent) -> EditorDefinitionRequest? {
        guard let request = symbolRequest(at: event) else { return nil }
        return EditorDefinitionRequest(symbol: request.symbol, characterOffset: request.characterOffset)
    }

    private func declarationRequest(at event: NSEvent) -> EditorDeclarationRequest? {
        guard supportsLanguageServerFormatting,
              let request = symbolRequest(at: event) else { return nil }
        return EditorDeclarationRequest(symbol: request.symbol, characterOffset: request.characterOffset)
    }

    private func typeDefinitionRequest(at event: NSEvent) -> EditorTypeDefinitionRequest? {
        guard supportsLanguageServerFormatting,
              let request = symbolRequest(at: event) else { return nil }
        return EditorTypeDefinitionRequest(symbol: request.symbol, characterOffset: request.characterOffset)
    }

    private func implementationRequest(at event: NSEvent) -> EditorImplementationRequest? {
        guard supportsLanguageServerFormatting,
              let request = symbolRequest(at: event) else { return nil }
        return EditorImplementationRequest(symbol: request.symbol, characterOffset: request.characterOffset)
    }

    private func referenceRequest(at event: NSEvent) -> EditorReferenceRequest? {
        guard let request = symbolRequest(at: event) else { return nil }
        return EditorReferenceRequest(symbol: request.symbol, characterOffset: request.characterOffset)
    }

    private func callHierarchyRequest(at event: NSEvent) -> EditorCallHierarchyRequest? {
        guard supportsLanguageServerFormatting,
              let request = symbolRequest(at: event) else { return nil }
        return EditorCallHierarchyRequest(symbol: request.symbol, characterOffset: request.characterOffset)
    }

    private func renameRequest(at event: NSEvent) -> EditorRenameRequest? {
        guard supportsLanguageServerFormatting,
              let request = symbolRequest(at: event) else { return nil }
        return EditorRenameRequest(symbol: request.symbol, characterOffset: request.characterOffset)
    }

    private func hoverRequest(at event: NSEvent) -> EditorHoverRequest? {
        guard let request = symbolRequest(at: event) else { return nil }
        return EditorHoverRequest(symbol: request.symbol, characterOffset: request.characterOffset)
    }

    private func completionRequest(at event: NSEvent) -> EditorCompletionRequest? {
        if selectedRange().length > 0 {
            let selected = selectedRange()
            let nsText = string as NSString
            guard NSMaxRange(selected) <= nsText.length else { return nil }
            let prefix = nsText.substring(with: selected)
            return EditorCompletionRequest(
                characterOffset: selected.location,
                replacementRange: selected,
                prefix: prefix
            )
        }

        let pointInView = convert(event.locationInWindow, from: nil)
        let index = characterIndex(at: pointInView) ?? selectedRange().location
        let prefixRange = completionPrefixRange(endingAt: index)
        let prefix = (string as NSString).substring(with: prefixRange)
        return EditorCompletionRequest(
            characterOffset: index,
            replacementRange: prefixRange,
            prefix: prefix
        )
    }

    private func signatureHelpRequest(at event: NSEvent) -> EditorSignatureHelpRequest? {
        let pointInView = convert(event.locationInWindow, from: nil)
        let index = characterIndex(at: pointInView) ?? selectedRange().location
        return EditorSignatureHelpRequest(characterOffset: index)
    }

    private func selectionRangeRequest(at event: NSEvent) -> EditorSelectionRangeRequest? {
        let nsText = string as NSString
        guard nsText.length > 0 else { return nil }
        let selected = selectedRange()
        if selected.length > 0, selected.location >= 0, NSMaxRange(selected) <= nsText.length {
            return EditorSelectionRangeRequest(characterOffset: selected.location, currentRange: selected)
        }

        let pointInView = convert(event.locationInWindow, from: nil)
        let index = characterIndex(at: pointInView) ?? selectedRange().location
        let bounded = min(max(0, index), nsText.length)
        return EditorSelectionRangeRequest(
            characterOffset: bounded,
            currentRange: NSRange(location: bounded, length: 0)
        )
    }

    private func rangeFormattingRequest() -> EditorRangeFormattingRequest? {
        let nsText = string as NSString
        let selected = selectedRange()
        guard selected.length > 0,
              selected.location >= 0,
              NSMaxRange(selected) <= nsText.length else {
            return nil
        }
        return EditorRangeFormattingRequest(range: selected)
    }

    private func codeActionRequest(at event: NSEvent) -> EditorCodeActionRequest? {
        guard supportsLanguageServerFormatting else { return nil }
        let nsText = string as NSString
        if selectedRange().length > 0 {
            let selected = selectedRange()
            guard selected.location >= 0, NSMaxRange(selected) <= nsText.length else { return nil }
            return EditorCodeActionRequest(characterOffset: selected.location, range: selected)
        }

        let pointInView = convert(event.locationInWindow, from: nil)
        let index = characterIndex(at: pointInView) ?? selectedRange().location
        let bounded = min(max(0, index), nsText.length)
        return EditorCodeActionRequest(characterOffset: bounded, range: NSRange(location: bounded, length: 0))
    }

    private func documentLink(at event: NSEvent) -> EditorDocumentLinkSpan? {
        guard !documentLinkSpans.isEmpty else { return nil }
        let pointInView = convert(event.locationInWindow, from: nil)
        guard let index = characterIndex(at: pointInView) else { return nil }
        return documentLinkSpans.first { NSLocationInRange(index, $0.range) }
    }

    private var supportsLanguageServerFormatting: Bool {
        EditorLanguageServiceRegistry.isFirstStageIDELanguage(detectedLanguage ?? scopeGuideLanguage)
    }

    private func symbolRequest(at event: NSEvent) -> (symbol: String, characterOffset: Int)? {
        if let selected = selectedSymbol(), !selected.isEmpty {
            return (selected, selectedRange().location)
        }
        let pointInView = convert(event.locationInWindow, from: nil)
        guard let index = characterIndex(at: pointInView) else { return nil }
        guard let symbol = symbol(at: index) else { return nil }
        return (symbol, index)
    }

    private func selectedSymbol() -> String? {
        let selected = selectedRange()
        guard selected.length > 0 else { return nil }
        let nsText = string as NSString
        guard NSMaxRange(selected) <= nsText.length else { return nil }
        let value = nsText.substring(with: selected)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \n\t\r`'\"()[]{}<>:,;"))
        return value.isEmpty ? nil : value
    }

    private func characterIndex(at point: NSPoint) -> Int? {
        guard let layoutManager, let textContainer else { return nil }
        var containerPoint = point
        containerPoint.x -= textContainerOrigin.x
        containerPoint.y -= textContainerOrigin.y
        let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        guard characterIndex >= 0, characterIndex < (string as NSString).length else { return nil }
        return characterIndex
    }

    private func symbol(at index: Int) -> String? {
        let nsText = string as NSString
        guard nsText.length > 0 else { return nil }
        let bounded = min(max(0, index), nsText.length - 1)
        let scalars = string.utf16.map { unichar($0) }
        guard scalars.indices.contains(bounded), Self.isSymbolCharacter(scalars[bounded]) else { return nil }

        var start = bounded
        var end = bounded
        while start > 0, Self.isSymbolCharacter(scalars[start - 1]) {
            start -= 1
        }
        while end + 1 < scalars.count, Self.isSymbolCharacter(scalars[end + 1]) {
            end += 1
        }

        let raw = nsText.substring(with: NSRange(location: start, length: end - start + 1))
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".-$"))
        return trimmed.isEmpty ? nil : trimmed
    }

    private func completionPrefixRange(endingAt index: Int) -> NSRange {
        let nsText = string as NSString
        guard nsText.length > 0 else { return NSRange(location: 0, length: 0) }
        let scalars = string.utf16.map { unichar($0) }
        let safeEnd = min(max(0, index), scalars.count)
        var start = safeEnd
        while start > 0, Self.isSymbolCharacter(scalars[start - 1]) {
            start -= 1
        }
        return NSRange(location: start, length: safeEnd - start)
    }

    private static func isSymbolCharacter(_ character: unichar) -> Bool {
        switch character {
        case 45, 46, 48...57, 65...90, 95, 97...122:
            return true
        default:
            return false
        }
    }

    private static func lineNumber(for location: Int, in text: NSString) -> Int {
        let boundedLocation = min(max(0, location), text.length)
        var lineStart = 0
        var lineEnd = 0
        var contentsEnd = 0
        text.getLineStart(
            &lineStart,
            end: &lineEnd,
            contentsEnd: &contentsEnd,
            for: NSRange(location: boundedLocation, length: 0)
        )
        let prefix = text.substring(with: NSRange(location: 0, length: lineStart))
        return prefix.components(separatedBy: .newlines).count
    }

    private func syntaxHighlightingMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Syntax Highlighting", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Syntax Highlighting")

        let detectedName = detectedLanguage?.displayName ?? "Plain Text"
        submenu.addItem(syntaxMenuItem(
            title: "Automatic (\(detectedName))",
            representedObject: SyntaxMenuToken.automatic,
            isSelected: syntaxHighlightingSelection == .automatic
        ))
        submenu.addItem(syntaxMenuItem(
            title: "Plain Text",
            representedObject: SyntaxMenuToken.plainText,
            isSelected: syntaxHighlightingSelection == .plainText
        ))
        submenu.addItem(.separator())

        for language in Language.allCases.sorted(by: { $0.displayName < $1.displayName }) {
            submenu.addItem(syntaxMenuItem(
                title: language.displayName,
                representedObject: language.rawValue,
                isSelected: syntaxHighlightingSelection == .language(language)
            ))
        }

        item.submenu = submenu
        return item
    }

    private func syntaxMenuItem(title: String, representedObject: String, isSelected: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(chooseSyntaxHighlighting(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = representedObject
        item.state = isSelected ? .on : .off
        return item
    }

    override func insertNewline(_ sender: Any?) {
        let indent = Self.leadingWhitespaceBefore(location: selectedRange().location, in: string)
        insertText("\n\(indent)", replacementRange: selectedRange())
    }

    override func insertTab(_ sender: Any?) {
        let selected = selectedRange()
        guard selected.length > 0 else {
            insertText("    ", replacementRange: selected)
            return
        }
        replaceSelectedLines(using: Self.indentingLines(_:))
    }

    override func insertBacktab(_ sender: Any?) {
        replaceSelectedLines(using: Self.outdentingLines(_:))
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        super.drawInsertionPoint(in: insertionPointRectMatchingFont(in: rect), color: color, turnedOn: flag)
    }

    private func insertionPointRectMatchingFont(in rect: NSRect) -> NSRect {
        guard let font else { return rect }

        let glyphHeight = ceil(font.ascender - font.descender)
        let targetHeight = min(rect.height, max(2, glyphHeight))
        var adjusted = rect
        adjusted.origin.y += floor((rect.height - targetHeight) / 2)
        adjusted.size.height = targetHeight
        return adjusted
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)

        if showsCurrentLineHighlight {
            currentLineColor.setFill()

            if let highlightRect = currentLineHighlightRect() {
                highlightRect.fill()
                lastCurrentLineHighlightRect = highlightRect
            }
        }

        drawFoldedPlaceholders(in: rect)
    }

    func invalidateCurrentLineHighlight() {
        guard showsCurrentLineHighlight else {
            lastCurrentLineHighlightRect = nil
            return
        }

        let nextRect = currentLineHighlightRect()
        let dirtyRects = [lastCurrentLineHighlightRect, nextRect].compactMap { $0 }
        if dirtyRects.isEmpty {
            needsDisplay = true
        } else {
            for rect in dirtyRects {
                setNeedsDisplay(rect.insetBy(dx: 0, dy: -1))
            }
        }
        lastCurrentLineHighlightRect = nextRect
    }

    private func currentLineHighlightRect() -> NSRect? {
        if string.isEmpty {
            // 与 gutter 的空文档分支保持同源：同一个正文字体、同一个
            // `textContainerOrigin.y`。任一侧改了另一侧要跟着改，否则
            // 空白标签页上的当前行高亮会左右错位。
            let lineHeight = font?.boundingRectForFont.height ?? 16
            return NSRect(
                x: 0,
                y: textContainerOrigin.y,
                width: bounds.width,
                height: lineHeight + 2
            )
        }

        guard let layoutManager else { return nil }

        let selectedLocation = min(selectedRange().location, max(0, string.utf16.count - 1))
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: selectedLocation)
        var lineGlyphRange = NSRange(location: 0, length: 0)
        let lineRect = layoutManager.lineFragmentRect(
            forGlyphAt: glyphIndex,
            effectiveRange: &lineGlyphRange,
            withoutAdditionalLayout: true
        )

        let y = lineRect.minY + textContainerOrigin.y
        return NSRect(x: 0, y: y, width: bounds.width, height: lineRect.height)
    }

    func toggleFold(at line: Int) {
        guard let guide = foldableGuide(startingAt: line) else { return }
        if foldedGuides.contains(guide) {
            foldedGuides.remove(guide)
        } else {
            foldedGuides.insert(guide)
        }
        foldLayoutIsClean = false
        invalidateFoldedRangesCache()
        applyFoldedScopes()
        needsDisplay = true
        enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }

    func clearFoldedScopes() {
        guard foldedGuides.isEmpty == false else { return }
        foldedGuides.removeAll()
        foldLayoutIsClean = false
        invalidateFoldedRangesCache()
        applyFoldedScopes()
        enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }

    /// Re-applies folding layout only when it is stale. Caret moves call this on
    /// every selection change, so the common (no-op) path must avoid touching the
    /// layout manager.
    func refreshFoldedScopesIfNeeded() {
        guard foldLayoutIsClean == false else { return }
        applyFoldedScopes()
    }

    func isFolded(_ guide: ScopeGuide) -> Bool {
        foldedGuides.contains(guide)
    }

    func foldableGuides() -> [ScopeGuide] {
        if let cachedFoldableGuides,
           cachedFoldableGuidesLanguage == scopeGuideLanguage,
           cachedFoldableGuidesUsedAuthoritativeLSP == languageServiceFoldingIsAuthoritative {
            return cachedFoldableGuides
        }
        let sourceGuides = languageServiceFoldingIsAuthoritative
            ? languageServiceFoldingGuides
            : ScopeGuideCalculator.guides(in: string, language: scopeGuideLanguage)
        let guides = sourceGuides
            .filter { $0.endLine - $0.startLine >= 2 }
        var guidesByStartLine: [Int: ScopeGuide] = [:]
        guidesByStartLine.reserveCapacity(guides.count)
        for guide in guides where guidesByStartLine[guide.startLine] == nil {
            // Preserve the array's first match when LSP ranges share a header.
            guidesByStartLine[guide.startLine] = guide
        }
        cachedFoldableGuidesByStartLine = guidesByStartLine
        cachedFoldableGuides = guides
        cachedFoldableGuidesLanguage = scopeGuideLanguage
        cachedFoldableGuidesUsedAuthoritativeLSP = languageServiceFoldingIsAuthoritative
        return guides
    }

    /// Shared by gutter drawing, hit testing, and fold toggling. Refresh through
    /// the array cache so language changes also rebuild the start-line index.
    func foldableGuide(startingAt line: Int) -> ScopeGuide? {
        _ = foldableGuides()
        return cachedFoldableGuidesByStartLine[line]
    }

    /// Drops both guide caches when text or language-server folding changes.
    func invalidateFoldableGuidesCache() {
        cachedFoldableGuides = nil
        cachedFoldableGuidesByStartLine.removeAll(keepingCapacity: true)
        cachedFoldableGuidesUsedAuthoritativeLSP = false
        // Folded ranges are keyed by line offsets, which shift when text changes.
        invalidateFoldedRangesCache()
    }

    func applyFoldedScopes() {
        guard let layoutManager, let textStorage, let textContainer else { return }
        // AppKit may replace TextKit delegates while mounting the text view into
        // a scroll view. Folding is a user-triggered layout boundary, so repair
        // the ownership here before invalidating line fragments.
        layoutManager.delegate = self
        let fullRange = NSRange(location: 0, length: textStorage.length)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: fullRange)

        guard foldedGuides.isEmpty == false else {
            // Nothing folded: invalidate from the previously-folded region down.
            // Content above never changed, so re-laying it out is wasted work —
            // the dominant cost behind the ~1 s fold/unfold stall on large files
            // once non-contiguous layout was enabled.
            invalidateFoldLayout(from: lastFoldInvalidationStart, in: layoutManager, fullRange: fullRange)
            ensureVisibleFoldLayout(in: layoutManager, textContainer: textContainer)
            lastFoldInvalidationStart = 0
            foldLayoutIsClean = true
            return
        }

        var earliestHiddenStart = textStorage.length
        for guide in foldedGuides {
            guard let hiddenRange = foldedCharacterRange(for: guide), hiddenRange.length > 0 else {
                continue
            }
            layoutManager.addTemporaryAttributes(
                [.foregroundColor: NSColor.clear],
                forCharacterRange: hiddenRange
            )
            earliestHiddenStart = min(earliestHiddenStart, hiddenRange.location)
        }

        // Only invalidate from the earliest fold downward. Lines above the first
        // folded scope keep their layout, so on a large file we re-lay-out only
        // the tail (and with non-contiguous layout, only its visible part).
        let invalidateStart = min(earliestHiddenStart, lastFoldInvalidationStart)
        invalidateFoldLayout(from: invalidateStart, in: layoutManager, fullRange: fullRange)
        ensureVisibleFoldLayout(in: layoutManager, textContainer: textContainer)
        lastFoldInvalidationStart = earliestHiddenStart
        foldLayoutIsClean = true
        needsDisplay = true
    }

    /// Invalidate glyphs/layout from `start` to the end of the document.
    private func invalidateFoldLayout(from start: Int, in layoutManager: NSLayoutManager, fullRange: NSRange) {
        let clampedStart = max(0, min(start, fullRange.length))
        let range = NSRange(location: clampedStart, length: fullRange.length - clampedStart)
        guard range.length >= 0 else { return }
        layoutManager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
        layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
    }

    /// Invalidating glyphs marks the old fragments stale but does not guarantee
    /// that NSTextView will rebuild them before its next paint. That left the
    /// disclosure triangle toggled while the old expanded rows stayed onscreen.
    /// Re-layout only the viewport synchronously so the fold is visible on the
    /// same click without bringing back full-document fold latency.
    private func ensureVisibleFoldLayout(
        in layoutManager: NSLayoutManager,
        textContainer: NSTextContainer?
    ) {
        guard let textContainer else { return }
        let visibleContainerRect = visibleRect.offsetBy(
            dx: -textContainerOrigin.x,
            dy: -textContainerOrigin.y
        )
        layoutManager.ensureLayout(forBoundingRect: visibleContainerRect, in: textContainer)
    }

    func isFoldedGlyphRange(_ glyphRange: NSRange, layoutManager: NSLayoutManager) -> Bool {
        guard foldedGuides.isEmpty == false else { return false }
        let characterRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        return foldedCharacterRanges().contains { NSIntersectionRange($0, characterRange).length > 0 }
    }

    /// Folded character ranges, cached. `isFoldedGlyphRange` is called by the
    /// layout-manager delegate for *every* line fragment laid out, and each
    /// `foldedCharacterRange(for:)` does an O(file) line scan — recomputing them
    /// per fragment was O(folds × file) per layout pass and the real cause of the
    /// fold stall on larger files. The cache is rebuilt only when the fold set or
    /// text changes.
    private var cachedFoldedCharacterRanges: [NSRange]?

    private func foldedCharacterRanges() -> [NSRange] {
        if let cachedFoldedCharacterRanges {
            return cachedFoldedCharacterRanges
        }
        let ranges = foldedGuides.compactMap { foldedCharacterRange(for: $0) }
        cachedFoldedCharacterRanges = ranges
        return ranges
    }

    private func invalidateFoldedRangesCache() {
        cachedFoldedCharacterRanges = nil
    }

    private func drawFoldedPlaceholders(in rect: NSRect) {
        guard let layoutManager,
              let textContainer,
              let font,
              foldedGuides.isEmpty == false,
              string.isEmpty == false else {
            return
        }

        let columnWidth = max(1, font.advancement(forGlyph: font.glyph(withName: "space")).width)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: max(10, font.pointSize - 2), weight: .medium),
            .foregroundColor: foldedPlaceholderColor,
        ]

        for guide in foldedGuides {
            guard let lineRect = lineFragmentRect(forLine: guide.startLine, layoutManager: layoutManager, textContainer: textContainer) else { continue }
            let y = textContainerOrigin.y + lineRect.minY + max(0, (lineRect.height - font.boundingRectForFont.height) / 2)
            guard rect.maxY >= y, rect.minY <= y + lineRect.height else { continue }

            let visibleText = Self.lineText(forLine: guide.startLine, in: string)
            let x = textContainerOrigin.x + CGFloat(visibleText.count + 2) * columnWidth
            let foldedLineCount = max(1, guide.endLine - guide.startLine)
            let placeholder = "... \(foldedLineCount) lines folded" as NSString
            let size = placeholder.size(withAttributes: attributes)
            let backgroundRect = NSRect(x: x - 4, y: y + 1, width: size.width + 8, height: size.height + 2)
            foldedPlaceholderBackgroundColor.setFill()
            backgroundRect.fill()
            placeholder.draw(at: NSPoint(x: x, y: y + 2), withAttributes: attributes)
        }
    }

    /// 提示标签的渲染字体。宽度测量与实际绘制必须用同一套，否则撑开的空白
    /// 和画出来的胶囊对不上。
    private var inlayHintFont: NSFont {
        let base = font ?? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        return NSFont.monospacedSystemFont(ofSize: max(9, base.pointSize - 3), weight: .regular)
    }

    private func inlayHintLabel(for hint: EditorInlayHintSpan) -> NSString {
        " \(hint.label) " as NSString
    }

    /// 一条提示占据的横向宽度（含胶囊左右各 1pt 的留白）。
    private func inlayHintWidth(for hint: EditorInlayHintSpan) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: inlayHintFont]
        return inlayHintLabel(for: hint).size(withAttributes: attributes).width + 2
    }

    /// 用 `.kern` 在每条提示**前一个字符**上撑出一段空白，让提示有地方落脚，
    /// 不再压在代码上。
    ///
    /// 为什么是 kern 而不是往 textStorage 里插字符：`string` 的字符索引必须和
    /// 磁盘文件、LSP 的位置、查找结果、保存内容严格一致，插入占位字符会让这
    /// 一切错位。kern 只是排版属性，不进文件、不改索引。
    ///
    /// 语法高亮走的是 `addAttributes`，不会洗掉 kern；但整篇 `setAttributedString`
    /// 之后需要重新调用本方法（见 EditorView 的 applyAttributedText）。
    func applyInlayHintSpacing() {
        guard let textStorage else { return }
        // 打字时每一次全量高亮替换都会走到这里。没有提示要撑开、也没有历史
        // kern 要清的时候必须原地返回：否则每个键都要跑一趟全文
        // removeAttribute + ensureLayout，代价高，还会在输入过程中扰动
        // 插入点（表现为光标忽然跳到文件末尾）和右侧大纲（不停闪动）。
        guard !inlayHintSpans.isEmpty || hasAppliedInlayHintSpacing else { return }

        let length = textStorage.length
        let fullRange = NSRange(location: 0, length: length)

        textStorage.beginEditing()
        // 先清掉上一轮撑开：文本编辑后旧位置会漂移，逐个记录反而容易错位，
        // 全文清除是唯一稳的做法（`.kern` 在本工程里由 inlay hints 独占）。
        if length > 0 {
            textStorage.removeAttribute(.kern, range: fullRange)
        }

        var applied = false
        for hint in inlayHintSpans {
            // location == 0 时前面没有字符可以挂 kern，只能不推开。行首提示
            // 在实际语言服务里极罕见。
            guard hint.location > 0, hint.location <= length else { continue }
            let anchor = NSRange(location: hint.location - 1, length: 1)
            guard NSMaxRange(anchor) <= length else { continue }
            textStorage.addAttribute(.kern, value: inlayHintWidth(for: hint), range: anchor)
            applied = true
        }
        textStorage.endEditing()

        // 撑开改变了排版。胶囊坐标是用 `withoutAdditionalLayout: true` 读的，
        // 不先把布局跑完就会拿到重排**前**的字形位置 —— 空白撑对了地方，
        // 胶囊却画到上一处去。没撑开任何东西时就不必付这笔钱。
        if applied, let layoutManager, let textContainer {
            layoutManager.ensureLayout(for: textContainer)
        }
        hasAppliedInlayHintSpacing = applied
    }

    /// 文本变化时调用：撤掉撑开并停止绘制，等新的 hints 到达再重建。
    /// 跟随编辑平移提示位置。
    ///
    /// 为什么不再是「编辑就把提示藏起来，等语言服务回新数据」：那样每敲一个字
    /// 提示都要消失、等 sourcekit-lsp 回包才重现（用户直观感受就是「没解析了」
    /// 和「解析好慢」）；更糟的是，如果敲完又删回原样，LSP 回的数组与旧值完全
    /// 相同，`didSet` 的值比较直接 return，提示就**再也不回来**了。
    ///
    /// 现在按编辑量把 location 挪一格即可：撑开用的 `.kern` 是字符属性，
    /// NSTextStorage 会自动让它跟着字符走，所以不需要重排，只要位置对上就行。
    /// 落在编辑范围内的提示无法准确定位，直接丢弃，等 LSP 回权威数据。
    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        // 只读地挪一下自己的数组，绝不在这个回调里回写 textStorage —— 那会重入，
        // 也正是之前把插入点顶到文件末尾的那类操作。
        shiftInlayHints(editedRange: editedRange, changeInLength: delta)
    }

    func shiftInlayHints(editedRange: NSRange, changeInLength delta: Int) {
        guard !inlayHintSpans.isEmpty, delta != 0 else { return }
        // `editedRange` 是编辑**后**的范围；换算回编辑前的末尾用于判断归属。
        let editStart = editedRange.location
        let priorEnd = editStart + max(0, editedRange.length - delta)

        var shifted: [EditorInlayHintSpan] = []
        shifted.reserveCapacity(inlayHintSpans.count)
        for hint in inlayHintSpans {
            if hint.location <= editStart {
                shifted.append(hint)
            } else if hint.location >= priorEnd {
                shifted.append(
                    EditorInlayHintSpan(
                        location: hint.location + delta,
                        label: hint.label,
                        kind: hint.kind,
                        tooltip: hint.tooltip
                    )
                )
            }
        }
        guard shifted != inlayHintSpans else { return }
        isShiftingInlayHints = true
        inlayHintSpans = shifted
        isShiftingInlayHints = false
    }

    fileprivate func drawInlayHints(in rect: NSRect) {
        guard let layoutManager,
              let textContainer,
              font != nil,
              !inlayHintSpans.isEmpty,
              !string.isEmpty else {
            return
        }

        let nsText = string as NSString
        let hintFont = inlayHintFont
        let attributes: [NSAttributedString.Key: Any] = [
            .font: hintFont,
            .foregroundColor: inlayHintForegroundColor,
        ]
        let capsuleColor = inlayHintBackgroundColor

        for hint in inlayHintSpans {
            guard hint.location >= 0, hint.location <= nsText.length else { continue }
            let point = inlayHintPoint(for: hint.location, layoutManager: layoutManager, textContainer: textContainer)
            guard point.y <= rect.maxY, point.y + hintFont.boundingRectForFont.height >= rect.minY else {
                continue
            }

            let label = inlayHintLabel(for: hint)
            let size = label.size(withAttributes: attributes)
            let width = inlayHintWidth(for: hint)
            // kern 撑出的空白落在提示位置**之前**：`location - 1` 的字符 advance
            // 变宽了，于是 location 处的字形整体右移了 width。空白区间就是
            // [新起点 - width, 新起点]，提示画进去正好，谁也不压谁。
            let originX = hint.location > 0 ? point.x - width : point.x
            let backgroundRect = NSRect(
                x: originX,
                y: point.y,
                width: size.width + 2,
                height: size.height + 1
            )
            let radius = min(4, backgroundRect.height / 2)
            let capsule = NSBezierPath(roundedRect: backgroundRect, xRadius: radius, yRadius: radius)
            capsuleColor.setFill()
            capsule.fill()
            label.draw(at: NSPoint(x: originX + 1, y: point.y), withAttributes: attributes)
        }
    }

    private func inlayHintPoint(
        for location: Int,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer
    ) -> NSPoint {
        let nsText = string as NSString
        let bounded = min(max(0, location), nsText.length)
        let characterIndex = min(max(0, bounded), max(0, nsText.length - 1))
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
        let lineRect = layoutManager.lineFragmentRect(
            forGlyphAt: glyphIndex,
            effectiveRange: nil,
            withoutAdditionalLayout: true
        )
        var glyphLocation = layoutManager.location(forGlyphAt: glyphIndex)
        if bounded == nsText.length {
            let glyphRect = layoutManager.boundingRect(
                forGlyphRange: NSRange(location: glyphIndex, length: 1),
                in: textContainer
            )
            glyphLocation.x = glyphRect.maxX
        }

        let y = textContainerOrigin.y + lineRect.minY + max(0, (lineRect.height - (font?.boundingRectForFont.height ?? lineRect.height)) / 2)
        return NSPoint(x: textContainerOrigin.x + glyphLocation.x, y: y + 1)
    }

    private func lineFragmentRect(
        forLine line: Int,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer
    ) -> NSRect? {
        let nsText = string as NSString
        guard nsText.length > 0 else { return nil }

        let characterIndex = Self.characterIndex(forLine: line, in: nsText)
        guard characterIndex < nsText.length else { return nil }

        let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
        var effectiveRange = NSRange(location: 0, length: 0)
        return layoutManager.lineFragmentRect(
            forGlyphAt: glyphIndex,
            effectiveRange: &effectiveRange,
            withoutAdditionalLayout: true
        )
    }

    private static func characterIndex(forLine targetLine: Int, in text: NSString) -> Int {
        guard targetLine > 1 else { return 0 }
        var line = 1
        var index = 0
        while index < text.length {
            if line == targetLine {
                return index
            }
            if text.character(at: index) == 10 {
                line += 1
                if line == targetLine {
                    return min(index + 1, text.length - 1)
                }
            }
            index += 1
        }
        return max(0, text.length - 1)
    }

    private func foldedCharacterRange(for guide: ScopeGuide) -> NSRange? {
        let nsText = string as NSString
        guard nsText.length > 0, guide.endLine > guide.startLine else { return nil }

        let start = Self.characterIndex(forLine: guide.startLine + 1, in: nsText)
        let endLineStart = Self.characterIndex(forLine: guide.endLine, in: nsText)
        let endLineRange = nsText.lineRange(for: NSRange(location: endLineStart, length: 0))
        let end = min(NSMaxRange(endLineRange), nsText.length)
        guard start < end else { return nil }
        return NSRange(location: start, length: end - start)
    }

    private static func lineText(forLine targetLine: Int, in text: String) -> String {
        let nsText = text as NSString
        guard nsText.length > 0 else { return "" }
        let location = characterIndex(forLine: targetLine, in: nsText)
        let range = nsText.lineRange(for: NSRange(location: location, length: 0))
        return nsText.substring(with: range)
            .trimmingCharacters(in: .newlines)
    }

    private func replaceSelectedLines(using transform: (String) -> String) {
        let nsText = string as NSString
        let lineRange = nsText.lineRange(for: selectedRange())
        let original = nsText.substring(with: lineRange)
        let replacement = transform(original)

        guard replacement != original else { return }
        shouldChangeText(in: lineRange, replacementString: replacement)
        textStorage?.replaceCharacters(in: lineRange, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: lineRange.location, length: (replacement as NSString).length))
    }

    nonisolated static func leadingWhitespaceBefore(location: Int, in text: String) -> String {
        guard !text.isEmpty else { return "" }

        let nsText = text as NSString
        let boundedLocation = min(max(0, location), nsText.length)
        var lineStart = 0
        var lineEnd = 0
        var contentsEnd = 0
        nsText.getLineStart(
            &lineStart,
            end: &lineEnd,
            contentsEnd: &contentsEnd,
            for: NSRange(location: boundedLocation, length: 0)
        )

        let linePrefix = nsText.substring(with: NSRange(location: lineStart, length: boundedLocation - lineStart))
        return String(linePrefix.prefix { $0 == " " || $0 == "\t" })
    }

    nonisolated static func indentingLines(_ text: String) -> String {
        transformLines(text) { "    \($0)" }
    }

    nonisolated static func outdentingLines(_ text: String) -> String {
        transformLines(text) { line in
            if line.hasPrefix("\t") {
                return String(line.dropFirst())
            }
            let removableSpaces = min(line.prefix { $0 == " " }.count, 4)
            return String(line.dropFirst(removableSpaces))
        }
    }

    private nonisolated static func transformLines(_ text: String, transform: (String) -> String) -> String {
        let endsWithNewline = text.hasSuffix("\n")
        var lines = text.components(separatedBy: "\n")
        if endsWithNewline {
            lines.removeLast()
        }

        let transformed = lines.map(transform).joined(separator: "\n")
        return endsWithNewline ? "\(transformed)\n" : transformed
    }
}

final class LineNumberRulerView: NSRulerView {
    weak var textView: NSTextView?
    var settings: EditorSettings = .default
    var theme: EditorTheme = .paper
    var font: NSFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    var changedLineNumbers: Set<Int> = []
    private var textDidChangeObserver: NSObjectProtocol?

    init(scrollView: NSScrollView, textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        textDidChangeObserver = NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification,
            object: textView,
            queue: nil
        ) { [weak self] _ in
            self?.clearLineCaches()
        }
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
    }

    deinit {
        if let textDidChangeObserver {
            NotificationCenter.default.removeObserver(textDidChangeObserver)
        }
    }

    override var requiredThickness: CGFloat {
        let digits = max(2, String(max(1, lineCount())).count)
        let digitWidth = max(7, font.advancement(forGlyph: font.glyph(withName: "zero")).width)
        return CGFloat(digits) * digitWidth + 34
    }

    func invalidateRuleThickness() {
        ruleThickness = requiredThickness
        lastThicknessDigits = String(max(1, lineCount())).count
        scrollView?.tile()
    }

    private var lastThicknessDigits: Int = 0

    /// `true` when the gutter's digit width has actually changed since the last
    /// `invalidateRuleThickness()` (i.e. the file crossed a power-of-10 boundary
    /// in line count). Lets callers skip the expensive `tile()` re-layout when
    /// the rendered gutter wouldn't change.
    func thicknessNeedsRefresh() -> Bool {
        let digits = max(2, String(max(1, lineCount())).count)
        return digits != lastThicknessDigits
    }

    override func draw(_ dirtyRect: NSRect) {
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        // Clip drawing to our own bounds. NSRulerView's drawing isn't clipped
        // automatically — line-number labels whose Y falls just above the
        // ruler's top end up rendering into the tab bar above (the "line 12
        // appearing in the tab bar row" glitch).
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()

        let backgroundOpacity = settings.editorGlassEnabled ? CGFloat(settings.editorSurfaceOpacity) : 1
        theme.backgroundColor.withAlphaComponent(backgroundOpacity).setFill()
        bounds.fill()

        guard let textView = textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return
        }

        let visibleRect = textView.visibleRect
        let relativePoint = convert(NSPoint.zero, from: textView)
        let numberFont = NSFont.monospacedDigitSystemFont(
            ofSize: max(10, CGFloat(settings.fontSize) - 2),
            weight: .regular
        )
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .right
        let attributes: [NSAttributedString.Key: Any] = [
            .font: numberFont,
            .foregroundColor: theme.gutterTextColor,
            .paragraphStyle: paragraphStyle,
        ]

        if textView.string.isEmpty {
            // 空文档没有 line fragment 可量，两侧各自估算行高。这里必须用
            // **正文字体**而不是 `numberFont`（行号字体比正文小 2pt）：
            // 编辑区的当前行高亮走 `QeditorTextView.currentLineHighlightRect()`，
            // 用的是正文字体的 boundingRect。用行号字体会让 gutter 的高亮块比
            // 编辑区内的矮一截，空白新标签页上一眼就能看出来错位。
            let bodyFont = textView.font ?? numberFont
            drawLineNumber(
                1,
                y: textView.textContainerOrigin.y + relativePoint.y,
                lineHeight: bodyFont.boundingRectForFont.height + 2,
                attributes: attributes,
                isCurrentLine: true
            )
            return
        }

        let foldingTextView = textView as? QeditorTextView
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        var glyphIndex = glyphRange.location
        let selectedLineGlyphRange = currentLineGlyphRange(
            layoutManager: layoutManager,
            selectedLocation: textView.selectedRange().location,
            textLength: textView.string.utf16.count
        )

        // The line number for the first visible character is computed once via a
        // full scan; every line after that is derived incrementally by counting
        // only the newlines in the gap from the previous line. This keeps the
        // ruler redraw at O(visible characters) instead of O(lines × file length),
        // which is what made scrolling large files sluggish.
        let nsString = textView.string as NSString
        var previousCharacterIndex: Int? = nil
        var lineNumber = 1

        while glyphIndex < NSMaxRange(glyphRange) {
            var lineGlyphRange = NSRange(location: 0, length: 0)
            let lineRect = layoutManager.lineFragmentRect(
                forGlyphAt: glyphIndex,
                effectiveRange: &lineGlyphRange,
                withoutAdditionalLayout: true
            )
            let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
            let startsLogicalLine = Self.startsLogicalLine(characterIndex: characterIndex, in: nsString)
            if let previousCharacterIndex {
                lineNumber += Self.newlineCount(in: nsString, from: previousCharacterIndex, to: characterIndex)
            } else {
                lineNumber = self.lineNumber(at: characterIndex)
            }
            previousCharacterIndex = characterIndex
            let y = relativePoint.y + textView.textContainerOrigin.y + lineRect.minY
            let foldGuide = startsLogicalLine ? foldingTextView?.foldableGuide(startingAt: lineNumber) : nil
            let isCurrentFragment = selectedLineGlyphRange.map { NSEqualRanges($0, lineGlyphRange) } ?? false

            drawLineNumber(
                lineNumber,
                y: y,
                lineHeight: lineRect.height,
                attributes: attributes,
                drawsNumber: startsLogicalLine,
                isCurrentLine: settings.highlightsCurrentLine && isCurrentFragment,
                isChanged: startsLogicalLine && changedLineNumbers.contains(lineNumber),
                foldGuide: foldGuide,
                isFolded: foldGuide.map { (textView as? QeditorTextView)?.isFolded($0) ?? false } ?? false
            )

            let nextGlyphIndex = NSMaxRange(lineGlyphRange)
            if nextGlyphIndex <= glyphIndex { break }
            glyphIndex = nextGlyphIndex
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard point.x <= 18,
              let textView = textView as? QeditorTextView,
              let line = lineNumber(atRulerY: point.y),
              textView.foldableGuide(startingAt: line) != nil else {
            super.mouseDown(with: event)
            return
        }

        textView.toggleFold(at: line)
    }

    private func drawLineNumber(
        _ lineNumber: Int,
        y: CGFloat,
        lineHeight: CGFloat,
        attributes: [NSAttributedString.Key: Any],
        drawsNumber: Bool = true,
        isCurrentLine: Bool,
        isChanged: Bool = false,
        foldGuide: ScopeGuide? = nil,
        isFolded: Bool = false
    ) {
        if isCurrentLine {
            theme.currentLineBackgroundColor.setFill()
            NSRect(x: 0, y: y, width: bounds.width, height: lineHeight).fill()
        }

        guard drawsNumber else { return }

        if isChanged {
            NSColor.systemBlue.withAlphaComponent(0.82).setFill()
            NSRect(x: 2, y: y + 3, width: 3, height: max(4, lineHeight - 6)).fill()
        }

        if foldGuide != nil {
            drawFoldToggle(y: y, lineHeight: lineHeight, isFolded: isFolded)
        }

        let text = "\(lineNumber)" as NSString
        let drawRect = NSRect(
            x: 18,
            y: y + max(0, (lineHeight - (attributes[.font] as? NSFont ?? font).boundingRectForFont.height) / 2),
            width: bounds.width - 26,
            height: lineHeight
        )
        text.draw(in: drawRect, withAttributes: attributes)
    }

    private func currentLineGlyphRange(
        layoutManager: NSLayoutManager,
        selectedLocation: Int,
        textLength: Int
    ) -> NSRange? {
        guard textLength > 0 else { return nil }
        let selectedCharacterIndex = min(max(0, selectedLocation), max(0, textLength - 1))
        let selectedGlyphIndex = layoutManager.glyphIndexForCharacter(at: selectedCharacterIndex)
        var selectedLineGlyphRange = NSRange(location: 0, length: 0)
        _ = layoutManager.lineFragmentRect(
            forGlyphAt: selectedGlyphIndex,
            effectiveRange: &selectedLineGlyphRange,
            withoutAdditionalLayout: true
        )
        return selectedLineGlyphRange.length > 0 ? selectedLineGlyphRange : nil
    }

    private func drawFoldToggle(y: CGFloat, lineHeight: CGFloat, isFolded: Bool) {
        let center = NSPoint(x: 10, y: y + lineHeight / 2)
        let path = NSBezierPath()

        if isFolded {
            path.move(to: NSPoint(x: center.x - 2, y: center.y - 4))
            path.line(to: NSPoint(x: center.x - 2, y: center.y + 4))
            path.line(to: NSPoint(x: center.x + 4, y: center.y))
        } else {
            path.move(to: NSPoint(x: center.x - 4, y: center.y + 2))
            path.line(to: NSPoint(x: center.x + 4, y: center.y + 2))
            path.line(to: NSPoint(x: center.x, y: center.y - 4))
        }

        path.close()
        theme.gutterTextColor.withAlphaComponent(0.82).setFill()
        path.fill()
    }

    private var cachedLineCount: Int = 1
    private var cachedLineCountForLength: Int = -1
    private var cachedLineStartOffsets: [Int] = [0]
    private var cachedLineStartOffsetsForLength: Int = -1
    /// Fixed UTF-16 window for `NSString.getCharacters`. One call per window
    /// avoids both per-unit ObjC messages and a second full-document buffer.
    private static let lineScanChunkSize = 16_384
    private var lineScanBuffer = [unichar](repeating: 0, count: LineNumberRulerView.lineScanChunkSize)

    private func clearLineCaches() {
        cachedLineCount = 1
        cachedLineCountForLength = -1
        cachedLineStartOffsets = [0]
        cachedLineStartOffsetsForLength = -1
    }

    private func lineCount() -> Int {
        guard let string = textView?.string, !string.isEmpty else { return 1 }
        // Reuse the count between text-change notifications; the length key
        // also catches programmatic replacements with a different UTF-16 length.
        // Length alone cannot detect equal-length edits that move or remove LF:
        // the didChangeNotification observer clears both line caches for those.
        let length = (string as NSString).length
        if length == cachedLineCountForLength {
            return cachedLineCount
        }
        let count = lineStartOffsets(in: string).count
        cachedLineCount = count
        cachedLineCountForLength = length
        return count
    }

    func lineNumber(at location: Int) -> Int {
        guard let string = textView?.string, !string.isEmpty else { return 1 }
        let nsString = string as NSString
        let boundedLocation = min(max(0, location), nsString.length)
        let starts = lineStartOffsets(in: string)
        var low = 0
        var high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= boundedLocation {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return max(1, low)
    }

    private func lineStartOffsets(in string: String) -> [Int] {
        let nsString = string as NSString
        let length = nsString.length
        if length == cachedLineStartOffsetsForLength {
            return cachedLineStartOffsets
        }
        var starts = [0]
        starts.reserveCapacity(max(1, cachedLineCount))
        guard length > 0 else {
            cachedLineStartOffsets = starts
            cachedLineStartOffsetsForLength = length
            return starts
        }
        // LF only (code unit 10). A trailing LF does not add a start, and CR
        // or a surrogate half never splits a line by itself.
        let chunkSize = lineScanBuffer.count
        var location = 0
        while location < length {
            let count = min(chunkSize, length - location)
            lineScanBuffer.withUnsafeMutableBufferPointer { pointer in
                nsString.getCharacters(pointer.baseAddress!, range: NSRange(location: location, length: count))
            }
            for index in 0..<count where lineScanBuffer[index] == 10 {
                let next = location + index + 1
                if next < length {
                    starts.append(next)
                }
            }
            location += count
        }
        cachedLineStartOffsets = starts
        cachedLineStartOffsetsForLength = length
        return starts
    }

    /// Counts newlines in the half-open character range `[from, to)`. Used to
    /// advance the visible line number incrementally instead of rescanning the
    /// document from the start for every gutter row.
    private static func newlineCount(in text: NSString, from: Int, to: Int) -> Int {
        let lower = min(max(0, from), text.length)
        let upper = min(max(lower, to), text.length)
        guard lower < upper else { return 0 }
        var count = 0
        for index in lower..<upper where text.character(at: index) == 10 {
            count += 1
        }
        return count
    }

    static func startsLogicalLine(characterIndex: Int, in text: NSString) -> Bool {
        let boundedIndex = min(max(0, characterIndex), text.length)
        return boundedIndex == 0 || text.character(at: boundedIndex - 1) == 10
    }

    private func lineNumber(atRulerY y: CGFloat) -> Int? {
        guard let textView = textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return nil
        }

        let relativePoint = convert(NSPoint.zero, from: textView)
        let textPoint = NSPoint(
            // Only Y is relevant for a gutter hit. Keeping X on the leading
            // edge avoids selecting the second glyph with larger editor fonts.
            x: 0,
            y: y - relativePoint.y - textView.textContainerOrigin.y
        )
        let glyphIndex = layoutManager.glyphIndex(for: textPoint, in: textContainer)
        var lineGlyphRange = NSRange(location: 0, length: 0)
        _ = layoutManager.lineFragmentRect(
            forGlyphAt: glyphIndex,
            effectiveRange: &lineGlyphRange,
            withoutAdditionalLayout: true
        )
        guard lineGlyphRange.length > 0 else { return nil }
        // `glyphIndex(for:in:)` chooses the glyph nearest the supplied X. The
        // previous implementation then required that exact glyph to be the
        // logical line start. At normal production font sizes the leading inset
        // lands on glyph 2, so a click directly on the visible triangle was
        // discarded. Resolve the fragment first and use its first character.
        let characterIndex = layoutManager.characterIndexForGlyph(at: lineGlyphRange.location)
        guard Self.startsLogicalLine(characterIndex: characterIndex, in: textView.string as NSString) else {
            return nil
        }
        return lineNumber(at: characterIndex)
    }
}
