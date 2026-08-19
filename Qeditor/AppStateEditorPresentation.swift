import Foundation
import AppKit

nonisolated enum EditorDefinitionFallbackPolicy {
    static func shouldFallbackToRegex(didReceiveLanguageServerResponse: Bool) -> Bool {
        !didReceiveLanguageServerResponse
    }
}

extension AppState {
    var canShowPreview: Bool {
        let language = effectiveLanguage
        return language == .markdown || language == .html
    }

    var detectedLanguage: Language? {
        openedFileURL.map(Language.fromURL) ?? nil
    }

    var syntaxHighlightingSelection: SyntaxHighlightingSelection {
        activeTab?.syntaxHighlightingSelection ?? .automatic
    }

    var effectiveLanguage: Language? {
        switch syntaxHighlightingSelection {
        case .automatic:
            return detectedLanguage
        case .plainText:
            return nil
        case .language(let language):
            return language
        }
    }

    func showFindBar() {
        isFindBarVisible = true
    }

    func hideFindBar() {
        isFindBarVisible = false
    }

    func showQuickOpen() {
        guard rootDirectory != nil else { return }
        quickOpenQuery = ""
        isQuickOpenVisible = true
    }

    func hideQuickOpen() {
        isQuickOpenVisible = false
        quickOpenQuery = ""
    }

    func showGoToLine() {
        guard activeTabID != nil else { return }
        goToLineText = ""
        isGoToLineVisible = true
    }

    func hideGoToLine() {
        isGoToLineVisible = false
        goToLineText = ""
    }

    func showCommandPalette() {
        commandPaletteQuery = ""
        isCommandPaletteVisible = true
    }

    func hideCommandPalette() {
        isCommandPaletteVisible = false
        commandPaletteQuery = ""
    }

    func showSymbolJump() {
        guard activeTabID != nil else { return }
        symbolJumpQuery = ""
        isSymbolJumpVisible = true
    }

    func hideSymbolJump() {
        isSymbolJumpVisible = false
        symbolJumpQuery = ""
    }

    func goToDefinition(request: EditorDefinitionRequest) {
        let fileURL = openedFileURL
        let language = effectiveLanguage
        let root = rootDirectory
        let text = fileContent

        if let fileURL,
           EditorLanguageServiceRegistry.isFirstStageIDELanguage(language) {
            Task { [weak self] in
                guard let self else { return }
                do {
                    let locations = try await self.editorLanguageServiceManager.definition(
                        fileURL: fileURL,
                        language: language,
                        rootDirectory: root,
                        text: text,
                        characterOffset: request.characterOffset
                    )
                    if let location = locations.first,
                       await self.navigateToLanguageServerLocation(location) {
                        return
                    }
                    if EditorDefinitionFallbackPolicy.shouldFallbackToRegex(didReceiveLanguageServerResponse: true) {
                        await MainActor.run {
                            self.goToRegexDefinition(symbol: request.symbol)
                        }
                    } else {
                        await MainActor.run {
                            NSSound.beep()
                        }
                    }
                    return
                } catch {
                    // Missing or failing language servers fall back to the
                    // lightweight resolver so existing editor behavior survives.
                    NSLog("[EditorLSP] definition lookup failed: %@", error.localizedDescription)
                }
                if EditorDefinitionFallbackPolicy.shouldFallbackToRegex(didReceiveLanguageServerResponse: false) {
                    await MainActor.run {
                        self.goToRegexDefinition(symbol: request.symbol)
                    }
                }
            }
            return
        }

        goToRegexDefinition(symbol: request.symbol)
    }

    func goToDeclaration(request: EditorDeclarationRequest) {
        guard let fileURL = openedFileURL,
              EditorLanguageServiceRegistry.isFirstStageIDELanguage(effectiveLanguage) else {
            NSSound.beep()
            return
        }

        let language = effectiveLanguage
        let root = rootDirectory
        let text = fileContent

        Task { [weak self] in
            guard let self else { return }
            do {
                let locations = try await self.editorLanguageServiceManager.declaration(
                    fileURL: fileURL,
                    language: language,
                    rootDirectory: root,
                    text: text,
                    characterOffset: request.characterOffset
                )
                if let location = locations.first,
                   await self.navigateToLanguageServerLocation(location) {
                    return
                }
            } catch {
                // Declaration lookup is semantic-only; do not fall back to a
                // regex match that may land on an implementation instead.
                NSLog("[EditorLSP] declaration lookup failed: %@", error.localizedDescription)
            }
            await MainActor.run {
                NSSound.beep()
            }
        }
    }

    func goToTypeDefinition(request: EditorTypeDefinitionRequest) {
        guard let fileURL = openedFileURL,
              EditorLanguageServiceRegistry.isFirstStageIDELanguage(effectiveLanguage) else {
            NSSound.beep()
            return
        }

        let language = effectiveLanguage
        let root = rootDirectory
        let text = fileContent

        Task { [weak self] in
            guard let self else { return }
            do {
                let locations = try await self.editorLanguageServiceManager.typeDefinition(
                    fileURL: fileURL,
                    language: language,
                    rootDirectory: root,
                    text: text,
                    characterOffset: request.characterOffset
                )
                if let location = locations.first,
                   await self.navigateToLanguageServerLocation(location) {
                    return
                }
            } catch {
                // Type definition has no reliable regex fallback; avoid jumping
                // to an unrelated text match when the language server cannot help.
                NSLog("[EditorLSP] type definition lookup failed: %@", error.localizedDescription)
            }
            await MainActor.run {
                NSSound.beep()
            }
        }
    }

    func goToImplementation(request: EditorImplementationRequest) {
        guard let fileURL = openedFileURL,
              EditorLanguageServiceRegistry.isFirstStageIDELanguage(effectiveLanguage) else {
            NSSound.beep()
            return
        }

        let language = effectiveLanguage
        let root = rootDirectory
        let text = fileContent

        Task { [weak self] in
            guard let self else { return }
            do {
                let locations = try await self.editorLanguageServiceManager.implementation(
                    fileURL: fileURL,
                    language: language,
                    rootDirectory: root,
                    text: text,
                    characterOffset: request.characterOffset
                )
                if let location = locations.first,
                   await self.navigateToLanguageServerLocation(location) {
                    return
                }
            } catch {
                // Implementation lookup is semantic-only; a regex fallback would
                // look confident while often landing on the wrong declaration.
                NSLog("[EditorLSP] implementation lookup failed: %@", error.localizedDescription)
            }
            await MainActor.run {
                NSSound.beep()
            }
        }
    }

    func goToRegexDefinition(symbol: String) {
        let currentFileURL = openedFileURL
        let rootDirectory = rootDirectory
        Task { [weak self] in
            let location = await Task.detached(priority: .userInitiated) {
                EditorDefinitionResolver.definition(
                    for: symbol,
                    from: currentFileURL,
                    rootDirectory: rootDirectory
                )
            }.value
            guard let self else { return }
            guard let location else {
                NSSound.beep()
                return
            }
            navigateToDefinitionLocation(location)
        }
    }

    func navigateToDefinitionLocation(_ location: EditorDefinitionLocation) {
        if openedFileURL?.standardizedFileURL == location.url.standardizedFileURL {
            navigateEditor(toLine: location.line)
            return
        }

        pendingDefinitionNavigation = location
        openEditorFile(location.url)
    }

    func toggleFocusMode() {
        isFocusModeEnabled.toggle()
    }

    @discardableResult
    func showEditor() -> Bool {
        if tabs.isEmpty {
            createNewTab()
        }
        isPreviewVisible = false
        isEditorTerminalVisible = false
        isFocusModeEnabled = false
        return EditorAppStateRegistry.shared.focusCurrentEditorWindow()
    }

    func togglePreview() {
        guard canShowPreview else { return }
        isPreviewVisible.toggle()
    }

}
