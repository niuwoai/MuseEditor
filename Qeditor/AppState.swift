//
//  AppState.swift
//  WillDeep
//
//  Created by rocky on 2026/5/27.
//

import Combine
import Foundation
import SwiftUI
import AppKit

/// Central observable state hub for the WillDeep app.
/// Manages the currently opened file URL, its text content, the dirty (edited) flag,
/// and the root directory for the sidebar file tree.
final class AppState: ObservableObject {
    nonisolated static let maxAgentToolRounds = 256
    nonisolated static let agentSidePanelResourceIdleTimeout: TimeInterval = 60 * 60

    @Published var openedFileURL: URL?
    @Published var fileContent: String {
        didSet {
            updateActiveTab { tab in
                if tab.content != fileContent {
                    tab.contentRevision += 1
                }
                tab.content = fileContent
            }
        }
    }
    @Published var isEdited: Bool {
        didSet {
            updateActiveTab { tab in
                tab.isEdited = isEdited
            }
        }
    }
    @Published var rootDirectory: URL?
    @Published var tabs: [EditorTab]
    @Published var activeTabID: EditorTab.ID?
    @Published private(set) var editorRenderRevision = 0
    @Published private(set) var editorHighlightRevision = 0
    @Published private(set) var editorNavigationRequest: EditorNavigationRequest?
    var pendingDefinitionNavigation: EditorDefinitionLocation?
    let editorLanguageServiceManager = EditorLanguageServiceManager()
    @Published var editorLanguageServiceOutlineItems: [EditorOutlineItem] = []
    @Published var editorLanguageServiceOutlineStatus: EditorLanguageServiceOutlineStatus = .unavailable
    @Published var editorWorkspaceSymbolItems: [EditorWorkspaceSymbolItem] = []
    @Published var editorWorkspaceSymbolSearchStatus: EditorWorkspaceSymbolSearchStatus = .unavailable
    @Published var isEditorWorkspaceSymbolSearchLoading = false
    @Published var editorLanguageServiceDiagnosticIssues: [EditorDiagnosticIssue] = []
    @Published var editorSemanticTokenSpans: [EditorSemanticTokenSpan] = []
    @Published var editorInlayHintSpans: [EditorInlayHintSpan] = []
    @Published var editorDocumentLinkSpans: [EditorDocumentLinkSpan] = []
    @Published var editorLanguageServiceFoldingGuides: [ScopeGuide] = []
    @Published var editorLanguageServiceFoldingStatus: EditorLanguageServiceFoldingStatus = .unavailable
    @Published var editorDocumentHighlightSpans: [EditorDocumentHighlightSpan] = []
    @Published var editorHoverInfo: EditorHoverInfo?
    @Published var editorCompletionPanel: EditorCompletionPanelState?
    @Published var editorSignatureHelpPanel: EditorSignatureHelpPanelState?
    @Published var editorCodeActionPanel: EditorCodeActionPanelState?
    @Published var editorReferencesPanel: EditorReferencesPanelState?
    @Published var editorCallHierarchyPanel: EditorCallHierarchyPanelState?
    @Published var editorTextSelectionRequest: EditorTextSelectionRequest?
    var editorLanguageServiceDiagnosticsURI: String?
    var editorLanguageServiceSemanticTokensURI: String?
    var editorLanguageServiceInlayHintsURI: String?
    var editorLanguageServiceDocumentLinksURI: String?
    var editorLanguageServiceFoldingURI: String?
    var editorLanguageServiceDocumentHighlightsURI: String?
    var editorLanguageServiceDiagnosticsHandlerInstalled = false
    var editorTextSelectionRevision = 0
    var editorDocumentHighlightRevision = 0
    var editorDocumentHighlightRequestKey: String?
    var editorWorkspaceSymbolRevision = 0
    var editorWorkspaceSymbolRequestKey: String?
    var editorLanguageServiceSynchronizationRevision = 0
    var editorLanguageServiceSynchronizationTask: Task<Void, Never>?
    @Published var isFindBarVisible = false
    @Published var findQuery = "" {
        didSet {
            activeFindIndex = 0
        }
    }
    @Published var replaceText = ""
    @Published var activeFindIndex = 0
    @Published var findReplaceScope: FindReplaceScope = .currentTab
    @Published var selectedFolderURL: URL?
    @Published var selectedSidebarFileURL: URL?
    @Published var imagePreviewURL: URL?
    @Published var isInspectorVisible = true
    @Published var inspectorMode: EditorInspectorMode = .minimap
    @Published var isFocusModeEnabled = false
    @Published var isPreviewVisible = false
    @Published var isSplitEditorVisible = false
    @Published var splitFileURL: URL?
    @Published var splitFileContent = ""
    @Published var isEditorTerminalVisible = false
    /// 编辑器内置终端的进程/标签控制器。原属 Agent 交互终端，Agent 模式
    /// 移除后由编辑器终端独占。
    let editorTerminalController = EditorTerminalController()
    @Published var isQuickOpenVisible = false
    @Published var quickOpenQuery = ""
    @Published var isGoToLineVisible = false
    @Published var goToLineText = ""
    @Published var isCommandPaletteVisible = false
    @Published var commandPaletteQuery = ""
    @Published var isSymbolJumpVisible = false
    @Published var symbolJumpQuery = ""
    @Published private(set) var recentFiles: [URL] = []
    @Published private(set) var recentFolders: [URL] = []
    @Published private(set) var cursorLine = 1
    @Published private(set) var cursorColumn = 1
    @Published private(set) var selectedCharacterCount = 0
    @Published private(set) var selectedLineCount = 0
    /// Current editor selection text for Agent request context. The UI only
    /// renders selection counts, so publishing the text itself would invalidate
    /// the Agent/sidebar view tree on every drag-selection event.
    private(set) var selectedText = ""
    @Published var hasExternalFileChanges = false
    @Published var gitStatus = GitRepositoryStatus()
    /// One-shot request to open a scheduled task's detail. A transcript
    /// scheduled-task card sets the routine id; the scheduled-tasks page
    /// observes it, opens that routine's editor sheet, then clears it.
    @Published var pendingRoutineDetailID: UUID?
    /// Cached few-shot block of the operator's prior hand-review decisions,
    /// appended to the auto-approve safety-judge system prompt. Rebuilt
    /// lazily behind `safetyJudgeHistoryTTL` (see safetyJudgeHistoryContext)
    /// — deliberately NOT recomputed per judge call, both to avoid re-reading
    /// the audit log each time and to keep the judge request prefix stable
    /// for provider prompt caching. Not `@Published`: UI never renders it.
    var cachedJudgeHistoryContext: String = ""
    var cachedJudgeHistoryBuiltAt: Date?
    /// App-lifetime cache of safety-judge YES verdicts, keyed by
    /// command + compact redacted task context) with a grant timestamp.
    /// Repeating the same reviewed action avoids a flash-model round trip,
    /// but changed arguments or task intent receive a fresh verdict. Denials
    /// are never cached, and danger-tier commands never reach the judge.
    var cachedJudgeAllowedVerdicts: [String: Date] = [:]
    /// Launch catalog loading is asynchronous. The Agent window uses this
    /// edge to run Goal recovery only after every persisted candidate is
    /// visible, avoiding a race with the initial empty in-memory list.
    @Published private(set) var hasLoadedAgentSessionCatalog = false

#if DEBUG
    /// Tests drive AppState flows synchronously, so the async catalog load
    /// never completes inside a test body and the dispatch-board projection
    /// gate (`synchronizeDispatchBoard()`) would stay shut. Tests that
    /// legitimately exercise board projection declare the catalog
    /// authoritative up front with this hook.
    func markSessionCatalogLoadedForTesting() {
        hasLoadedAgentSessionCatalog = true
    }
#endif

    /// Display-ready Quick Open file list, backed by `ProjectFileListCache`.
    /// Populated instantly from disk cache on project open, then verified and
    /// backfilled by a background scan. `QuickOpenPanel` filters this in-memory
    /// array per keystroke instead of re-walking the project tree.
    @Published private(set) var quickOpenFiles: [URL] = []
    @Published var editorSettings: EditorSettings {
        didSet {
            // Same contract as `editorTerminalSettings` below: a value
            // adopted from another AppState's save notification is taken
            // as-is — never re-saved or re-broadcast. The old echo save
            // could still hold a stale snapshot in its pending work item,
            // overwrite the store with it, and its notification would then
            // revert this instance's newer edit AND cancel that edit's
            // pending save — which is exactly how the editor toggles kept
            // "forgetting" their state across launches.
            // Only a real change hits the store: re-assigning an equal
            // value must not broadcast (every live AppState adopts each
            // broadcast, and that churn cancels their pending UI work).
            if !isApplyingExternalEditorSettings, oldValue != editorSettings {
                EditorSettingsStore.save(editorSettings.normalized())
            }
            scheduleEditorSettingsSideEffects()
        }
    }
    /// True while adopting an editor-settings change broadcast by another
    /// AppState, so the didSet above doesn't echo it back out.
    private var isApplyingExternalEditorSettings = false
    @Published var editorTerminalSettings: EditorTerminalSettings = EditorTerminalSettingsStore.load() {
        didSet {
            // When the sync notification below pushes a change in from another
            // AppState (e.g. the Settings window's own instance), just take the
            // value — don't re-save or re-broadcast — so terminals observing
            // THIS instance update live without echoing back out.
            guard !isApplyingExternalTerminalSettings else { return }
            let normalized = editorTerminalSettings.normalized()
            if normalized != editorTerminalSettings {
                editorTerminalSettings = normalized
                return
            }
            EditorTerminalSettingsStore.save(normalized)
            // Broadcast so every other live AppState reloads — this is what
            // makes a color-scheme / font change in Settings apply to the
            // side-panel terminal immediately instead of only after relaunch.
            NotificationCenter.default.post(name: .editorTerminalSettingsDidChange, object: self)
        }
    }
    /// True while applying an external terminal-settings change so the didSet
    /// above doesn't echo it back out (infinite loop guard).
    private var isApplyingExternalTerminalSettings = false
    private var terminalSettingsSyncSubscription: AnyCancellable?
    var editorTerminalSession = EditorTerminalSession()

    /// Internal flag to suppress re-entrant `onChange` processing when a URL
    /// change is a programmatic revert (e.g. binary file rejected, user cancelled).
    var suppressURLChangeProcessing = false
    // rc42: dropped `private` so the file-ops extension (split into
    // AppStateFileOperations.swift) can read/write these flags. They remain
    // implementation details — no external module sees them.
    var isApplyingTabSnapshot = false
    private var closedTabs: [EditorTab] = []
    var knownModificationDates: [URL: Date] = [:]
    var securityScopedAccessURLs: Set<URL> = []
    var gitStatusRefreshTask: Task<Void, Never>?
    private var quickOpenRefreshTask: Task<Void, Never>?
    private var editorSettingsSideEffectsWorkItem: DispatchWorkItem?
    private var editorSettingsObserver: AnyCancellable?
    /// Republishes the ACTIVE runtime's `objectWillChange` through
    /// AppState's own publisher so SwiftUI bindings against the
    /// delegated `appState.agent*` properties refresh when the active
    /// runtime mutates.
    ///
    /// Critical: only the active runtime forwards. rc4 briefly tried
    /// forwarding every runtime so the sidebar busy dot could see
    /// background turns, but that turned every stream delta on any
    /// background runtime into a global SwiftUI invalidation — chat
    /// pane scrolling + a live transcript + N sidebar dots animating
    /// + delta-per-token republish = main thread melts. The sidebar
    /// dot now observes its runtime directly via `@ObservedObject`
    /// inside `AgentSessionRowStatusDot`, so background runtime
    /// changes only repaint that one row.
    private var activeRuntimeSubscription: AnyCancellable?
    private var activeRuntimeForwardTask: Task<Void, Never>?
    /// rc482 perf: while the user is typing in the composer, the keystroke
    /// writes `activeRuntime.input` (a `@Published`), whose `objectWillChange`
    /// is forwarded below into `AppState.objectWillChange`. That forward
    /// repaints EVERY `appState`-observing view — including the whole
    /// composer pill row (Model/Workspace/Mode/… pickers), amplified 3× by
    /// the strip's `ViewThatFits`. `sample` showed ~90% of the main thread
    /// rebuilding those pill view-lists on each keystroke → typing echo lag +
    /// startup spike. The composer's NSTextView is its own source of truth
    /// and the pills don't depend on the draft, so we suppress *only* the
    /// per-keystroke forward; the buffer (`runtime.input`) still updates so
    /// send / external readers see live text. Programmatic writers (prefill,
    /// slash-clear, voice, message-edit) leave this false so their writes
    /// still repaint the composer.
    var suppressActiveRuntimeForward: Bool = false
    /// Republishes background job registry changes through AppState so
    /// any view binding `appState.*` repaints when a job starts /
    /// finishes / streams output. Views that need finer-grained
    /// updates can `@ObservedObject` the registry directly.
    private var jobRegistrySubscription: AnyCancellable?
    private var mediaTaskRegistrySubscription: AnyCancellable?
    private var sessionSaveFailureSubscription: AnyCancellable?
    @Published var availableAppUpdate: AppUpdateMeta?
    @Published var isDownloadingAppUpdate = false
    var appUpdateCheckTask: Task<Void, Never>?
    // A 方案删除了 cfg → library 的回灌方向，此前的 reentrancy 守卫
    // (`isReconcilingProviderLibrary`) 不再需要。

    // MARK: - Per-provider concurrency (v1.49 rc3)
    //
    // Allow multiple sessions to run simultaneously, but cap each
    // provider so a routine fleet can't sprint past its rate limit.
    // The cap is per `providerID` (not per baseURL) — same provider,
    // different base URL, still one quota pool.
    //
    // When the cap is hit, additional dispatches go into
    // `pendingDispatchQueue` (FIFO) and drain as soon as a slot frees.


    var inFlightCountByProvider: [String: Int] = [:]
    var pendingDispatchQueue: [PendingDispatch] = []

    struct PendingDispatch {
        let text: String
        let providerID: String
        let enqueuedAt: Date
    }

    init(
        openedFileURL: URL? = nil,
        fileContent: String = "",
        isEdited: Bool = false,
        rootDirectory: URL? = nil,
        editorSettings: EditorSettings = EditorSettingsStore.load()
    ) {
        self.openedFileURL = openedFileURL
        self.fileContent = fileContent
        self.isEdited = isEdited
        self.rootDirectory = rootDirectory
        if let openedFileURL {
            let tab = EditorTab(url: openedFileURL, content: fileContent, isEdited: isEdited)
            self.tabs = [tab]
            self.activeTabID = tab.id
        } else {
            self.tabs = []
            self.activeTabID = nil
        }
        self.editorSettings = editorSettings.normalized()
        self.inspectorMode = self.editorSettings.preferredInspectorMode
        self.recentFiles = RecentItemsStore.loadFiles()
        self.recentFolders = RecentItemsStore.loadFolders()
        self.editorSettingsObserver = NotificationCenter.default
            .publisher(for: EditorSettingsStore.didChangeNotification)
            .compactMap { $0.object as? EditorSettings }
            .sink { [weak self] settings in
                guard let self else { return }
                let normalizedSettings = settings.normalized()
                guard self.editorSettings != normalizedSettings else { return }
                self.isApplyingExternalEditorSettings = true
                self.editorSettings = normalizedSettings
                self.isApplyingExternalEditorSettings = false
            }
        startAppUpdateChecks()
        // Keep terminal settings in sync across AppState instances (the
        // Settings window builds its own instance). When any instance saves,
        // reload here so `editorTerminalSettings` observers — and thus the live
        // terminals — re-apply appearance immediately rather than at relaunch.
        terminalSettingsSyncSubscription = NotificationCenter.default
            .publisher(for: .editorTerminalSettingsDidChange)
            .sink { [weak self] note in
                guard let self, (note.object as AnyObject) !== self else { return }
                let loaded = EditorTerminalSettingsStore.load()
                guard loaded != self.editorTerminalSettings else { return }
                self.isApplyingExternalTerminalSettings = true
                self.editorTerminalSettings = loaded
                self.isApplyingExternalTerminalSettings = false
            }
    }

    deinit {
        gitStatusRefreshTask?.cancel()
        quickOpenRefreshTask?.cancel()
        activeRuntimeSubscription?.cancel()
        activeRuntimeForwardTask?.cancel()
        jobRegistrySubscription?.cancel()
        mediaTaskRegistrySubscription?.cancel()
        sessionSaveFailureSubscription?.cancel()
        appUpdateCheckTask?.cancel()
        terminalSettingsSyncSubscription?.cancel()
        // rc38 attempted to cancel every background runtime's
        // requestTask here via `MainActor.assumeIsolated { … }`, which
        // works in production (AppState is held by SwiftUI as a
        // @StateObject, so dealloc happens on the main thread) but
        // crashes the Swift Testing harness, where release sites are
        // sometimes nonisolated and the precondition trips. The
        // background-runtime task is now cancelled explicitly at the
        // call sites that retire a session (`deleteAgentSession`, app
        // termination, etc), not on deinit — see the
        // commentary on those for the new policy.
        for url in securityScopedAccessURLs {
            url.stopAccessingSecurityScopedResource()
        }
    }



    private func scheduleActiveRuntimeForward() {
        guard activeRuntimeForwardTask == nil else { return }
        activeRuntimeForwardTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.activeRuntimeForwardTask = nil
            guard !self.suppressActiveRuntimeForward else { return }
            self.objectWillChange.send()
        }
    }

    var activeTab: EditorTab? {
        guard let activeTabID else { return nil }
        return tabs.first { $0.id == activeTabID }
    }

    nonisolated static func sameFileURL(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL.path == rhs.standardizedFileURL.path
    }

    func tabIndex(for url: URL) -> Array<EditorTab>.Index? {
        tabs.firstIndex { Self.sameFileURL($0.url, url) }
    }

    func isOpenedFile(_ url: URL) -> Bool {
        openedFileURL.map { Self.sameFileURL($0, url) } ?? false
    }

    /// Memoization slot for `findMatchRanges`. Pre-rc38 the computed
    /// property scanned the whole file on every SwiftUI body read, and
    /// the find bar + editor + status bar all read it once per render,
    /// burning O(file size) per render on large files. The find bar is
    /// the bottleneck — a 1 MB file plus a multi-char query was visibly
    /// laggy. Cache key is (content identity hash, query, fileContent
    /// count); set to nil any time we know either input may have shifted
    /// (we DON'T proactively invalidate — the key-based lookup handles
    /// stale entries naturally on the next access).
    private struct FindMatchCache {
        let contentHash: Int
        let query: String
        let ranges: [NSRange]
    }
    private var findMatchCache: FindMatchCache?

    var findMatchRanges: [NSRange] {
        let hash = fileContent.hashValue
        if let cached = findMatchCache,
           cached.contentHash == hash,
           cached.query == findQuery {
            return cached.ranges
        }
        let ranges = Self.findRanges(in: fileContent, query: findQuery)
        findMatchCache = FindMatchCache(contentHash: hash, query: findQuery, ranges: ranges)
        return ranges
    }

    var activeFindRange: NSRange? {
        let ranges = findMatchRanges
        guard !ranges.isEmpty else { return nil }
        return ranges[min(activeFindIndex, ranges.count - 1)]
    }

    /// Memoization slot for `changedLineNumbers`. Same reasoning as
    /// `findMatchCache`: this property is read from the gutter renderer
    /// + change-bar overlay + tab title dirty-dot, so a typo in a 5K-line
    /// file triggers three line-diffs per keystroke.
    private struct ChangedLinesCache {
        let currentRevision: Int
        let savedRevision: Int
        let lines: Set<Int>
    }
    private var changedLinesCache: ChangedLinesCache?
    private struct ChangedLinesComputationKey: Equatable {
        let tabID: EditorTab.ID
        let currentRevision: Int
        let savedRevision: Int
    }
    private var changedLinesComputationKey: ChangedLinesComputationKey?
    private var changedLinesComputationWorkItem: DispatchWorkItem?

    var changedLineNumbers: Set<Int> {
        guard let activeTab else { return [] }
        if !activeTab.isEdited {
            changedLinesComputationWorkItem?.cancel()
            changedLinesComputationWorkItem = nil
            changedLinesComputationKey = nil
            let cache = ChangedLinesCache(
                currentRevision: activeTab.contentRevision,
                savedRevision: activeTab.savedContentRevision,
                lines: []
            )
            changedLinesCache = cache
            return cache.lines
        }
        if let cached = changedLinesCache,
           cached.currentRevision == activeTab.contentRevision,
           cached.savedRevision == activeTab.savedContentRevision {
            return cached.lines
        }
        scheduleChangedLinesComputation(for: activeTab)
        var provisional = changedLinesCache?.lines ?? []
        provisional.insert(max(1, cursorLine))
        return provisional
    }

    private func scheduleChangedLinesComputation(for tab: EditorTab) {
        let key = ChangedLinesComputationKey(
            tabID: tab.id,
            currentRevision: tab.contentRevision,
            savedRevision: tab.savedContentRevision
        )
        guard changedLinesComputationKey != key else { return }
        changedLinesComputationWorkItem?.cancel()
        changedLinesComputationKey = key
        let current = tab.content
        let saved = tab.savedContent
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let lines = Self.changedLineNumbers(current: current, saved: saved)
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.changedLinesComputationKey == key,
                      self.activeTab?.id == key.tabID,
                      self.activeTab?.contentRevision == key.currentRevision,
                      self.activeTab?.savedContentRevision == key.savedRevision else {
                    return
                }
                self.changedLinesCache = ChangedLinesCache(
                    currentRevision: key.currentRevision,
                    savedRevision: key.savedRevision,
                    lines: lines
                )
                self.changedLinesComputationKey = nil
                self.changedLinesComputationWorkItem = nil
                self.objectWillChange.send()
            }
        }
        changedLinesComputationWorkItem = workItem
        DispatchQueue.global(qos: .userInitiated).asyncAfter(
            deadline: .now() + 0.08,
            execute: workItem
        )
    }

    func updateSelectionInfo(
        line: Int,
        column: Int,
        selectedCharacters: Int,
        selectedLines: Int,
        selectedText: String = "",
        characterOffset: Int? = nil
    ) {
        let nextLine = max(1, line)
        let nextColumn = max(1, column)
        let nextSelectedCharacters = max(0, selectedCharacters)
        let nextSelectedLines = max(0, selectedLines)
        if cursorLine != nextLine {
            cursorLine = nextLine
        }
        if cursorColumn != nextColumn {
            cursorColumn = nextColumn
        }
        if selectedCharacterCount != nextSelectedCharacters {
            selectedCharacterCount = nextSelectedCharacters
        }
        if selectedLineCount != nextSelectedLines {
            selectedLineCount = nextSelectedLines
        }
        if self.selectedText != selectedText {
            self.selectedText = selectedText
        }
        if let characterOffset {
            refreshEditorDocumentHighlights(characterOffset: characterOffset, selectedLength: selectedCharacters)
        }
    }

    func navigateEditor(toLine line: Int) {
        guard line > 0 else { return }
        let nextRevision = (editorNavigationRequest?.revision ?? 0) + 1
        editorNavigationRequest = EditorNavigationRequest(line: line, revision: nextRevision)
    }

    func openExternalURL(_ url: URL, createsMissingFileIfNeeded: Bool = false) {
        let fileURL = url.isFileURL ? url : URL(fileURLWithPath: url.path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory) else {
            if createsMissingFileIfNeeded {
                createMissingExternalFile(at: fileURL)
            }
            return
        }

        if isDirectory.boolValue {
            registerRecentFolder(fileURL)
            setRootDirectory(fileURL)
            refreshGitStatus()
            persistSession()
            return
        }

        // Don't auto-promote the file's parent to `rootDirectory`. That used to
        // load the whole FileTree + run a recursive Quick Open scan + git
        // status for every "open file" — fatal latency when the parent is a
        // huge dir like ~/Downloads. The sidebar only appears now when the
        // user explicitly opens a folder (⇧⌘O / Open Folder…).
        openEditorFile(fileURL)
    }

    func createMissingExternalFile(at fileURL: URL) {
        let parentURL = fileURL.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parentURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            showFileOperationError("The parent folder does not exist: \(parentURL.path)")
            return
        }

        do {
            try Data().write(to: fileURL, options: [.atomic])
            openEditorFile(fileURL, performsSafetyChecks: false)
            notifyEditorLanguageServiceWatchedFileChanged(url: fileURL, type: .created)
            persistSession()
        } catch {
            openMissingExternalFileDraft(at: fileURL)
            showFileOperationError("Opened an unsaved file for \"\(fileURL.path)\" because it could not be created yet: \(error.localizedDescription)")
        }
    }

    func openMissingExternalFileDraft(at fileURL: URL) {
        if let index = tabs.firstIndex(where: { $0.url == fileURL }) {
            activeTabID = tabs[index].id
        } else {
            let tab = EditorTab(url: fileURL, content: "", savedContent: "", isEdited: true)
            tabs.append(tab)
            activeTabID = tab.id
        }

        imagePreviewURL = nil
        selectedSidebarFileURL = fileURL
        registerRecentFolder(fileURL.deletingLastPathComponent())

        isApplyingTabSnapshot = true
        suppressURLChangeProcessing = true
        openedFileURL = fileURL
        fileContent = ""
        isEdited = true
        isApplyingTabSnapshot = false
        bumpEditorRenderRevision()
        bumpEditorHighlightRevision()
        updateWindowTitle(url: fileURL, isEdited: true)
        persistSession()
    }

    func openFolderURL(_ url: URL, openInNewWindow: ((URL) -> Void)? = nil) {
        registerRecentFolder(url)

        if let openInNewWindow {
            openInNewWindow(url)
            return
        }

        setRootDirectory(url)
        refreshGitStatus()
        persistSession()
    }

    nonisolated static func isExistingDirectory(_ url: URL) -> Bool {
        let fileURL = url.isFileURL ? url : URL(fileURLWithPath: url.path)
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    func registerRecentFile(_ url: URL) {
        recentFiles = RecentItemsStore.add(url, to: recentFiles)
        RecentItemsStore.saveFiles(recentFiles)
    }

    func registerRecentFolder(_ url: URL) {
        recentFolders = RecentItemsStore.add(url, to: recentFolders)
        RecentItemsStore.saveFolders(recentFolders)
    }

    func gitStatusKind(for url: URL) -> GitFileStatusKind? {
        gitStatus.kind(for: url)
    }

    private static func existingFile(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
    }


    func invalidateAgentChangedFileURLCache() {
    }

    /// Refresh the Quick Open file list: serve the disk cache immediately (if
    /// present), then verify it against a fresh background scan and backfill any
    /// differences. Load / scan / URL rebuild / save all run in `Task.detached`;
    /// only the `@Published` assignment hops back to the main actor.
    ///
    /// Important: under default MainActor isolation, a plain `Task { }` stays on
    /// the main thread — reconstructing thousands of URLs with
    /// `appendingPathComponent` there is what hung old iMacs at workspace open
    /// (spindump: `URL.appendingPathComponent` / `deletingLastPathComponent`).
    func refreshProjectFileList() {
        quickOpenRefreshTask?.cancel()

        guard let rootDirectory else {
            quickOpenFiles = []
            return
        }

        let targetRoot = rootDirectory.standardizedFileURL
        let rootPath = targetRoot.path
        let limit = Self.quickOpenFileLimit

        quickOpenRefreshTask = Task { [weak self] in
            // 1. Serve cache instantly (if any) — rebuild URLs off-main too.
            let cachedPayload = await Task.detached(priority: .userInitiated) { () -> (entries: [ProjectFileListCache.Entry]?, urls: [URL]?) in
                guard let cached = ProjectFileListCache.load(forRootPath: rootPath) else {
                    return (nil, nil)
                }
                let urls = ProjectFileListCache.fileURLs(from: cached, root: targetRoot, limit: limit)
                return (cached.entries, urls)
            }.value

            if let urls = cachedPayload.urls, !Task.isCancelled {
                self?.applyQuickOpenFiles(urls, ifRootMatches: rootPath)
            }

            guard !Task.isCancelled else { return }

            // 2. Verify with a full scan; save + rebuild stay off the main actor.
            let cachedEntries = cachedPayload.entries
            let scannedURLs = await Task.detached(priority: .utility) { () -> [URL]? in
                let scanned = ProjectFileListCache.scan(root: targetRoot, limit: limit)
                if let cachedEntries, !ProjectFileListCache.differs(cachedEntries, scanned.entries) {
                    return nil
                }
                ProjectFileListCache.save(scanned)
                return ProjectFileListCache.fileURLs(from: scanned, root: targetRoot, limit: limit)
            }.value

            guard !Task.isCancelled, let scannedURLs else { return }
            self?.applyQuickOpenFiles(scannedURLs, ifRootMatches: rootPath)
        }
    }

    @MainActor
    private func applyQuickOpenFiles(_ urls: [URL], ifRootMatches rootPath: String) {
        // Guard against a fast project switch clobbering the new project's list.
        guard rootDirectory?.standardizedFileURL.path == rootPath else { return }
        quickOpenFiles = urls
    }

    func openTerminalHere(_ url: URL? = nil) {
        let targetURL = terminalTargetURL(for: url)
        editorTerminalSession.setWorkingDirectory(targetURL)
        isEditorTerminalVisible = true
    }

    func toggleEditorTerminal(_ url: URL? = nil) {
        if isEditorTerminalVisible {
            isEditorTerminalVisible = false
            return
        }
        openTerminalHere(url)
    }

    func openTerminalSettings() {
        EditorSettingsNavigation.shared.open(.terminal)
    }

    func copyPath(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    func copyRelativePath(_ url: URL) {
        let path = relativePath(for: url)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func createNewFile(in directoryURL: URL, completion: (() -> Void)? = nil) {
        promptForName(
            title: "New File",
            message: "Create a file in \(directoryURL.lastPathComponent).",
            placeholder: "Untitled.txt"
        ) { [weak self] name in
            guard let self else { return }
            let fileURL = directoryURL.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: fileURL.path) else {
                self.showFileOperationError("A file or folder named \"\(name)\" already exists.")
                return
            }

            do {
                try Data().write(to: fileURL)
                openEditorFile(fileURL)
                refreshGitStatus()
                notifyEditorLanguageServiceWatchedFileChanged(url: fileURL, type: .created)
                completion?()
            } catch {
                showFileOperationError(error.localizedDescription)
            }
        }
    }

    func createNewFolder(in directoryURL: URL, completion: (() -> Void)? = nil) {
        promptForName(
            title: "New Folder",
            message: "Create a folder in \(directoryURL.lastPathComponent).",
            placeholder: "Untitled Folder"
        ) { [weak self] name in
            guard let self else { return }
            let folderURL = directoryURL.appendingPathComponent(name, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: folderURL.path) else {
                self.showFileOperationError("A file or folder named \"\(name)\" already exists.")
                return
            }

            do {
                try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: false)
                registerRecentFolder(folderURL)
                selectedFolderURL = folderURL
                refreshGitStatus()
                notifyEditorLanguageServiceWatchedFileChanged(url: folderURL, type: .created)
                completion?()
            } catch {
                showFileOperationError(error.localizedDescription)
            }
        }
    }

    func activateNextTab() {
        guard tabs.count > 1,
              let activeTabID,
              let index = tabs.firstIndex(where: { $0.id == activeTabID }) else {
            return
        }
        let nextIndex = (index + 1) % tabs.count
        activateTab(id: tabs[nextIndex].id)
    }

    func activatePreviousTab() {
        guard tabs.count > 1,
              let activeTabID,
              let index = tabs.firstIndex(where: { $0.id == activeTabID }) else {
            return
        }
        let previousIndex = (index - 1 + tabs.count) % tabs.count
        activateTab(id: tabs[previousIndex].id)
    }

    func activateTab(atDisplayIndex displayIndex: Int) {
        guard displayIndex > 0, displayIndex <= tabs.count else { return }
        activateTab(id: tabs[displayIndex - 1].id)
    }

    func createNewTab() {
        let tab = EditorTab(url: Self.untitledTabURL(), isUntitled: true)
        tabs.append(tab)
        activeTabID = tab.id
        imagePreviewURL = nil
        selectedSidebarFileURL = nil
        applySnapshot(from: tab, suppressURLChange: true)
    }

    func setSyntaxHighlightingSelection(_ selection: SyntaxHighlightingSelection) {
        updateActiveTab { tab in
            tab.syntaxHighlightingSelection = selection
        }
        bumpEditorHighlightRevision()
        persistSession()
    }

    func reopenClosedTab() {
        guard let tab = closedTabs.popLast() else { return }
        if activateTab(for: tab.url) {
            return
        }
        tabs.append(tab)
        activeTabID = tab.id
        applySnapshot(from: tab, suppressURLChange: true)
    }

    func duplicateCurrentLine() {
        fileContent = Self.duplicateLine(at: cursorLine, in: fileContent)
        isEdited = true
        navigateEditor(toLine: cursorLine + 1)
    }

    func moveCurrentLineUp() {
        let result = Self.moveLine(at: cursorLine, direction: -1, in: fileContent)
        guard result.text != fileContent else { return }
        fileContent = result.text
        isEdited = true
        navigateEditor(toLine: result.line)
    }

    func moveCurrentLineDown() {
        let result = Self.moveLine(at: cursorLine, direction: 1, in: fileContent)
        guard result.text != fileContent else { return }
        fileContent = result.text
        isEdited = true
        navigateEditor(toLine: result.line)
    }

    func openContainingFolder() {
        guard let openedFileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([openedFileURL])
    }

    func openSplitFile() {
        let panel = NSOpenPanel()
        panel.title = "Open Split File"
        panel.message = "Select a text file to show beside the current editor."
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.loadSplitFile(from: url)
        }
    }

    func closeSplitEditor() {
        isSplitEditorVisible = false
        splitFileURL = nil
        splitFileContent = ""
    }

    func reloadCurrentFileFromDisk() {
        guard let openedFileURL else { return }
        loadFile(from: openedFileURL, fallbackURL: openedFileURL, allowLargeFile: true)
        hasExternalFileChanges = false
    }

    func refreshExternalFileStatus() {
        // 每 10 秒被状态栏定时器调用一次。`hasExternalFileChanges` 是
        // @Published，无条件赋值即使值没变也会发 objectWillChange —— 菜单
        // 命令通过 @FocusedObject 订阅同一个 AppState，于是整棵菜单树被
        // 重建，正在展开的菜单会当场变样（AppKit 自动注入的「显示标签页
        // 栏」「进入全屏幕」等标准项直接消失）。只在值真的变化时才写。
        let updated: Bool
        if let openedFileURL,
           let knownDate = knownModificationDates[openedFileURL],
           let currentDate = Self.modificationDate(at: openedFileURL) {
            updated = currentDate > knownDate
        } else {
            updated = false
        }
        guard hasExternalFileChanges != updated else { return }
        hasExternalFileChanges = updated
    }

    func findNext() {
        let ranges = findMatchRanges
        guard !ranges.isEmpty else { return }
        activeFindIndex = (activeFindIndex + 1) % ranges.count
    }

    func findPrevious() {
        let ranges = findMatchRanges
        guard !ranges.isEmpty else { return }
        activeFindIndex = (activeFindIndex - 1 + ranges.count) % ranges.count
    }

    @discardableResult
    func replaceCurrentFindMatch() -> Bool {
        let ranges = findMatchRanges
        guard !ranges.isEmpty else { return false }

        let index = min(activeFindIndex, ranges.count - 1)
        let range = ranges[index]
        let mutable = NSMutableString(string: fileContent)
        mutable.replaceCharacters(in: range, with: replaceText)
        fileContent = mutable as String
        isEdited = true

        let nextRanges = findMatchRanges
        activeFindIndex = nextRanges.isEmpty ? 0 : min(index, nextRanges.count - 1)
        return true
    }

    @discardableResult
    func replaceAllFindMatches() -> Int {
        switch findReplaceScope {
        case .currentTab:
            return replaceAllInCurrentTab()
        case .openTabs:
            return replaceAllInOpenTabs()
        case .selectedFolder:
            return replaceAllInSelectedFolder()
        }
    }

    @discardableResult
    private func replaceAllInCurrentTab() -> Int {
        let ranges = findMatchRanges
        guard !ranges.isEmpty else { return 0 }

        let mutable = NSMutableString(string: fileContent)
        for range in ranges.reversed() {
            mutable.replaceCharacters(in: range, with: replaceText)
        }
        fileContent = mutable as String
        isEdited = true
        activeFindIndex = 0
        return ranges.count
    }

    @discardableResult
    private func replaceAllInOpenTabs() -> Int {
        guard !findQuery.isEmpty else { return 0 }

        var replacementCount = 0
        for index in tabs.indices {
            let ranges = Self.findRanges(in: tabs[index].content, query: findQuery)
            guard !ranges.isEmpty else { continue }

            let replaced = Self.replacingRanges(ranges, in: tabs[index].content, with: replaceText)
            if tabs[index].content != replaced {
                tabs[index].contentRevision += 1
            }
            tabs[index].content = replaced
            tabs[index].isEdited = true
            replacementCount += ranges.count
        }

        if let activeTabID, let activeIndex = tabs.firstIndex(where: { $0.id == activeTabID }) {
            isApplyingTabSnapshot = true
            fileContent = tabs[activeIndex].content
            isEdited = tabs[activeIndex].isEdited
            isApplyingTabSnapshot = false
        }

        activeFindIndex = 0
        return replacementCount
    }

    @discardableResult
    private func replaceAllInSelectedFolder() -> Int {
        guard !findQuery.isEmpty, let folder = selectedFolderURL ?? rootDirectory else {
            return 0
        }

        var replacementCount = 0
        let fileURLs = Self.textFileURLs(in: folder)

        for url in fileURLs {
            if let tabIndex = tabs.firstIndex(where: { $0.url == url }) {
                let ranges = Self.findRanges(in: tabs[tabIndex].content, query: findQuery)
                guard !ranges.isEmpty else { continue }

                let replaced = Self.replacingRanges(ranges, in: tabs[tabIndex].content, with: replaceText)
                do {
                    try replaced.write(to: url, atomically: true, encoding: .utf8)
                    if tabs[tabIndex].content != replaced {
                        tabs[tabIndex].contentRevision += 1
                    }
                    tabs[tabIndex].content = replaced
                    if tabs[tabIndex].savedContent != replaced {
                        tabs[tabIndex].savedContentRevision += 1
                    }
                    tabs[tabIndex].savedContent = replaced
                    tabs[tabIndex].isEdited = false
                    replacementCount += ranges.count
                } catch {
                    continue
                }
                continue
            }

            guard let data = try? Self.readFileData(from: url),
                  let content = String(data: data, encoding: .utf8) ?? Optional(Self.decodeText(from: data)) else {
                continue
            }

            let ranges = Self.findRanges(in: content, query: findQuery)
            guard !ranges.isEmpty else { continue }

            let replaced = Self.replacingRanges(ranges, in: content, with: replaceText)
            do {
                try replaced.write(to: url, atomically: true, encoding: .utf8)
                replacementCount += ranges.count
            } catch {
                continue
            }
        }

        if let activeTabID, let activeIndex = tabs.firstIndex(where: { $0.id == activeTabID }) {
            isApplyingTabSnapshot = true
            fileContent = tabs[activeIndex].content
            isEdited = tabs[activeIndex].isEdited
            isApplyingTabSnapshot = false
        }

        activeFindIndex = 0
        return replacementCount
    }


    func beginOpeningTab(for url: URL) {
        if activateTab(for: url) {
            return
        }

        let tab = EditorTab(url: url)
        tabs.append(tab)
        activeTabID = tab.id
        applySnapshot(from: tab, suppressURLChange: true)
    }

    @discardableResult
    func activateTab(id: EditorTab.ID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == id }) else {
            return false
        }
        imagePreviewURL = nil
        selectedSidebarFileURL = tab.url
        activeTabID = id
        applySnapshot(from: tab, suppressURLChange: true)
        return true
    }

    func openImagePreview(_ url: URL) {
        selectedSidebarFileURL = url
        imagePreviewURL = url
        registerRecentFile(url)
        registerRecentFolder(url.deletingLastPathComponent())
        updateWindowTitle(url: url, isEdited: false)
        persistSession()
    }

    func closeImagePreview() {
        imagePreviewURL = nil
        selectedSidebarFileURL = openedFileURL
        if let activeTab {
            updateWindowTitle(url: activeTab.url, isEdited: activeTab.isEdited)
        } else {
            updateWindowTitle(url: nil, isEdited: false)
        }
    }

    @discardableResult
    func activateTab(for url: URL) -> Bool {
        guard let index = tabIndex(for: url) else {
            return false
        }
        let tab = tabs[index]
        return activateTab(id: tab.id)
    }

    func closeActiveTab() {
        guard let activeTabID else {
            return
        }
        closeTab(id: activeTabID)
    }

    func closeTab(id: EditorTab.ID) {
        guard var index = tabs.firstIndex(where: { $0.id == id }) else {
            return
        }

        if tabs[index].isEdited {
            let tab = tabs[index]
            let alert = NSAlert()
            alert.messageText = L10n.CloseTab.unsavedTitle
            alert.informativeText = L10n.CloseTab.unsavedMessage(tab.title)
            alert.addButton(withTitle: L10n.CloseTab.save)
            alert.addButton(withTitle: L10n.CloseTab.discard)
            alert.addButton(withTitle: L10n.CloseTab.cancel)
            alert.alertStyle = .warning

            switch alert.runModal() {
            case .alertFirstButtonReturn:
                guard saveTabBeforeClosing(at: index) else {
                    return
                }
            case .alertThirdButtonReturn:
                return
            default:
                break
            }

            // The modal alert (and the save panel behind it) spins a nested
            // runloop where main-queue work can mutate `tabs`; the index we
            // captured before the dialog may be stale. Re-resolve by id.
            guard let refreshedIndex = tabs.firstIndex(where: { $0.id == id }) else {
                return
            }
            index = refreshedIndex
        }

        let wasActive = tabs[index].id == activeTabID
        let closedTab = tabs.remove(at: index)
        closedTabs.append(closedTab)
        closedTabs = Array(closedTabs.suffix(10))

        guard wasActive else {
            persistSession()
            return
        }

        if tabs.isEmpty {
            activeTabID = nil
            isApplyingTabSnapshot = true
            suppressURLChangeProcessing = true
            openedFileURL = nil
            fileContent = ""
            isEdited = false
            isApplyingTabSnapshot = false
            bumpEditorRenderRevision()
            bumpEditorHighlightRevision()
            updateWindowTitle(url: nil, isEdited: false)
            persistSession()
            return
        }

        let nextIndex = min(index, tabs.count - 1)
        let nextTab = tabs[nextIndex]
        activeTabID = nextTab.id
        applySnapshot(from: nextTab, suppressURLChange: true)
    }

    func applySnapshot(from tab: EditorTab, suppressURLChange: Bool) {
        isApplyingTabSnapshot = true
        if suppressURLChange, openedFileURL != tab.url {
            suppressURLChangeProcessing = true
        }
        openedFileURL = tab.url
        fileContent = tab.content
        isEdited = tab.isEdited
        isApplyingTabSnapshot = false
        bumpEditorRenderRevision()
        bumpEditorHighlightRevision()
        updateWindowTitle(url: tab.url, isEdited: tab.isEdited)
        persistSession()
    }

    func bumpEditorRenderRevision() {
        editorRenderRevision += 1
    }

    func bumpEditorHighlightRevision() {
        editorHighlightRevision += 1
    }

    private func scheduleEditorSettingsSideEffects() {
        editorSettingsSideEffectsWorkItem?.cancel()

        // Persistence happens synchronously in the property's didSet — a
        // pending async save could be dropped at quit or cancelled by a
        // notification echo (see the didSet comment). This work item only
        // coalesces the per-instance UI side effects across rapid changes
        // (e.g. a font-size slider drag).
        let normalizedSettings = editorSettings.normalized()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.inspectorMode != normalizedSettings.preferredInspectorMode {
                self.inspectorMode = normalizedSettings.preferredInspectorMode
            }
            self.bumpEditorRenderRevision()
            self.bumpEditorHighlightRevision()
        }

        editorSettingsSideEffectsWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    func updateActiveTab(_ mutation: (inout EditorTab) -> Void) {
        guard !isApplyingTabSnapshot,
              let activeTabID,
              let index = tabs.firstIndex(where: { $0.id == activeTabID }) else {
            return
        }
        mutation(&tabs[index])
    }

    func updateActiveTabAfterURLChange(to url: URL) {
        guard let activeTabID,
              let index = tabs.firstIndex(where: { $0.id == activeTabID }) else {
            return
        }
        tabs[index].url = url
        if tabs[index].content != fileContent {
            tabs[index].contentRevision += 1
        }
        tabs[index].content = fileContent
        if tabs[index].savedContent != fileContent {
            tabs[index].savedContentRevision += 1
        }
        tabs[index].savedContent = fileContent
        tabs[index].isEdited = isEdited
        tabs[index].isUntitled = false
    }

    private func saveTabBeforeClosing(at index: Int) -> Bool {
        guard tabs.indices.contains(index) else { return false }
        let tab = tabs[index]

        if tab.isUntitled {
            let previousActiveTabID = activeTabID
            activeTabID = tab.id
            applySnapshot(from: tab, suppressURLChange: true)
            let saved = saveCurrentFileAs()
            if !saved, let previousActiveTabID {
                activateTab(id: previousActiveTabID)
            }
            return saved
        }

        do {
            try tab.content.write(to: tab.url, atomically: true, encoding: .utf8)
            if tabs[index].savedContent != tab.content {
                tabs[index].savedContentRevision += 1
            }
            tabs[index].savedContent = tab.content
            tabs[index].isEdited = false
            return true
        } catch {
            let saveAlert = NSAlert()
            saveAlert.messageText = L10n.CloseTab.saveFailedTitle
            saveAlert.informativeText = L10n.CloseTab.saveFailedMessage(tab.title, error.localizedDescription)
            saveAlert.alertStyle = .critical
            saveAlert.addButton(withTitle: L10n.CloseTab.ok)
            saveAlert.runModal()
            return false
        }
    }

    private static func untitledTabURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("willdeep-untitled-\(UUID().uuidString)")
            .appendingPathExtension("txt")
    }

    func updateWindowTitle(url: URL?, isEdited: Bool) {
        // 生产路径上调用全部从主线程发起；但 XeditTests 在 cooperative
        // pool（非主）里 sync 跑 `appState.saveCurrentFile()` → 这里 →
        // `NSApp.keyWindow` 跨线程。macOS 15 的 Main Thread Checker
        // 只 warn，macOS 26 把它升为 fatal NSInternalInconsistency
        // ("NSWindow geometry should only be modified on the main
        // thread!") 直接终止测试进程，rc10 升完 runner 后 CI 就卡在
        // 这里。窗口标题只是 UI 装饰，主线程之外的调用 async hop 就行。
        let applyTitle: () -> Void = { [weak self] in
            guard let window = NSApplication.shared.keyWindow else { return }
            window.title = self?.activeTab?.title ?? url?.lastPathComponent ?? ""
            window.isDocumentEdited = isEdited
        }
        if Thread.isMainThread {
            applyTitle()
        } else {
            DispatchQueue.main.async(execute: applyTitle)
        }
    }

}

extension AppState {
    nonisolated static func isRecentItemEligibleForTesting(_ url: URL) -> Bool {
        RecentItemsStore.isEligible(url)
    }
}
