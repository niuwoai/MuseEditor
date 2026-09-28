//
//  QeditorApp.swift
//  Qeditor
//
//  Created by rocky on 2026/5/27.
//

import SwiftUI
import AppKit
import Combine

@main
struct QeditorApp: App {
    @NSApplicationDelegateAdaptor(QeditorAppDelegate.self) private var appDelegate

    var body: some Scene {
        let defaultSize = Self.defaultWindowSize

        // Qeditor 是纯本地编辑器：Editor 是唯一的主场景，plain launch
        // 直接落到编辑器窗口。Agent 模式（独立窗口、侧栏面板、圆桌）
        // 已整体移除。
        WindowGroup(id: EditorWindowID.value) {
            WindowRootView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: defaultSize.width, height: defaultSize.height)
        .commands {
            QeditorCommands()
        }

        // 「打开文件夹…」与 CLI 传入的路径经 `openWindow(value:)` 落到这里。
        // 注意不要给它 `.handlesExternalEvents(matching: ["*"])`：那会把普通
        // 启动也路由进这个 value-based 场景，而它没有 URL payload 就不开窗。
        WindowGroup(for: URL.self) { $url in
            WindowRootView(initialExternalURL: url)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: defaultSize.width, height: defaultSize.height)

        WindowGroup(for: TerminalShortcutEditorRequest.self) { $request in
            TerminalShortcutEditorWindowRoot(request: $request)
        }
        .defaultSize(width: 1_120, height: 760)

        Settings {
            SettingsRootView()
        }
    }

    /// First-launch default window size: ~80% of the main screen's
    /// visible width and ~85% of its height, centered by SwiftUI. Only
    /// applies when there's no restored frame, so a user's later resize
    /// is respected across relaunches.
    private static var defaultWindowSize: CGSize {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = max(900, visible.width * 0.80)
        let height = max(600, visible.height * 0.85)
        return CGSize(width: width, height: height)
    }
}

private struct SettingsRootView: View {
    @ObservedObject private var registry = EditorAppStateRegistry.shared

    var body: some View {
        Group {
            if let appState = registry.current {
                EditorSettingsView()
                    .environmentObject(appState)
                    .id(ObjectIdentifier(appState))
                    // 设置窗口是独立 scene，不吃 ContentView 那条
                    // `.preferredColorScheme`。浅色皮肤（淡雾森林/水墨宣纸）
                    // 下若系统是 dark，设置窗口仍是深色外观，语义色/材质控件
                    // 与皮肤浅底冲突、文字看不清。这里让设置窗口也跟随皮肤明暗。
                    .tint(appState.editorSettings.interfaceSkin.palette.accent)
                    .preferredColorScheme(appState.editorSettings.interfaceSkin.preferredColorScheme)
            } else {
                Color.clear
            }
        }
        .onAppear {
            registry.ensureHeadlessFallback()
        }
    }
}

/// Window id 字符串字面值集中放一处，菜单 / openWindow / SwiftUI 三处
/// 都用同一个，避免拼错。
enum EditorWindowID {
    static let value = "editor-window"
}

/// 菜单命令独立成 Commands 结构体，@FocusedObject 只能放这里、
/// 不能放回 App 顶层：@FocusedObject 订阅 AppState.objectWillChange，
/// 挂在 App 上时每次 publish（流式期间每个 token、动画期间每帧的
/// focused-value preference 重算）都会重跑 App.body → WindowGroup
/// 场景重建 → 全窗口布局缓存作废 → transcript 全量 CoreText 重排，
/// 配合常驻呼吸动画曾把主线程钉死在 98% CPU（1.58.0-rc9 修复）。
/// 放在 Commands 里，invalidation 只波及菜单树。
private struct QeditorCommands: Commands {
    /// 只订阅菜单需要的值快照；动作执行时再去 registry 取当前聚焦窗口的
    /// AppState。这样 AppState 的高频 publish 不会重建菜单树。
    @FocusedValue(\.editorMenuState) private var menuState
    @Environment(\.openWindow) private var openWindow

    private var appState: AppState? {
        EditorAppStateRegistry.shared.current
    }

    private var state: EditorMenuState {
        menuState ?? EditorMenuState()
    }

    var body: some Commands {
            CommandGroup(replacing: .appInfo) {
                Button(L10n.About.menuItem) {
                    Task { @MainActor in
                        AboutWindowOpener.open()
                    }
                }

                Button(L10n.AppUpdate.checkForUpdates) {
                    AppUpdateController.shared.checkForUpdates()
                }
            }

            CommandGroup(replacing: .newItem) {
                Button(L10n.Menu.fileNewWindow) {
                    openWindow(id: EditorWindowID.value)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button(L10n.Menu.fileNewTab) {
                    appState?.createNewTab()
                }
                .keyboardShortcut("t", modifiers: .command)

                Button(L10n.Menu.fileOpenFile) {
                    appState?.openFile()
                }
                .keyboardShortcut("O", modifiers: .command)

                Button(L10n.Menu.fileOpenFolder) {
                    appState?.openFolder { url in
                        openWindow(value: url)
                    }
                }
                .keyboardShortcut("O", modifiers: [.command, .shift])

                // A plain SwiftUI Window/WindowGroup does not always install
                // the platform's `.saveItem` command-placement anchor. Keep
                // Save beside the file commands we already own so it cannot
                // disappear from non-DocumentGroup editor windows.
                Divider()

                Button(L10n.Menu.fileSave) {
                    appState?.saveCurrentFile()
                }
                .keyboardShortcut("S", modifiers: .command)

                Button(L10n.Menu.fileSaveAs) {
                    appState?.saveCurrentFileAs()
                }
                .keyboardShortcut("S", modifiers: [.command, .shift])
            }

            CommandGroup(after: .textEditing) {
                Button(L10n.Menu.editCommandPalette) {
                    appState?.showCommandPalette()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Button(L10n.Menu.editQuickOpen) {
                    appState?.showQuickOpen()
                }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(!state.hasRootDirectory)

                Button(L10n.Menu.editGoToLine) {
                    appState?.showGoToLine()
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(!state.hasActiveTab)

                Button(L10n.Menu.editGoToSymbol) {
                    appState?.showSymbolJump()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!state.hasActiveTab)

                Button(L10n.Menu.editFind) {
                    appState?.showFindBar()
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(!state.hasActiveTab)

                Button(L10n.Menu.editFindNext) {
                    appState?.findNext()
                }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(!state.hasFindMatches)

                Button(L10n.Menu.editFindPrevious) {
                    appState?.findPrevious()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!state.hasFindMatches)

                Button(L10n.Menu.editDuplicateLine) {
                    appState?.duplicateCurrentLine()
                }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(!state.hasActiveTab)

                Button(L10n.Menu.editMoveLineUp) {
                    appState?.moveCurrentLineUp()
                }
                .keyboardShortcut(.upArrow, modifiers: .option)
                .disabled(!state.hasActiveTab)

                Button(L10n.Menu.editMoveLineDown) {
                    appState?.moveCurrentLineDown()
                }
                .keyboardShortcut(.downArrow, modifiers: .option)
                .disabled(!state.hasActiveTab)
            }

            CommandGroup(after: .toolbar) {
                Button(L10n.Menu.viewToggleFocusMode) {
                    appState?.toggleFocusMode()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!state.hasActiveTab)

                Button(L10n.Menu.viewTogglePreview) {
                    appState?.togglePreview()
                }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!state.canShowPreview)

                Button(L10n.Menu.viewToggleTerminal) {
                    appState?.toggleEditorTerminal(appState?.openedFileURL ?? appState?.rootDirectory)
                }
                .keyboardShortcut("j", modifiers: .command)
                .disabled(!state.canToggleTerminal)

                Button(L10n.Menu.viewOpenSplitFile) {
                    appState?.openSplitFile()
                }
                .keyboardShortcut("\\", modifiers: [.command, .option])

                Button(L10n.Menu.viewOpenContainingFolder) {
                    appState?.openContainingFolder()
                }
                .disabled(!state.hasOpenedFile)

                Button(L10n.Menu.viewToggleInspector) {
                    appState?.isInspectorVisible.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!state.hasActiveTab)

            }

            CommandGroup(before: .windowArrangement) {
                Button(L10n.Menu.windowPreviousTab) {
                    appState?.activatePreviousTab()
                }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(state.tabCount < 2)

                Button(L10n.Menu.windowNextTab) {
                    appState?.activateNextTab()
                }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(state.tabCount < 2)

                ForEach(1...9, id: \.self) { index in
                    Button(L10n.Menu.windowSelectTabIndex(String(index))) {
                        appState?.activateTab(atDisplayIndex: index)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index)")), modifiers: .command)
                    .disabled(state.tabCount < index)
                }

                Button(L10n.Menu.windowReopenClosedTab) {
                    appState?.reopenClosedTab()
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])

                Button(L10n.Menu.windowCloseTab) {
                    appState?.closeActiveTab()
                }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(!state.hasActiveTab)
            }
    }

}

private struct WindowRootView: View {
    @StateObject private var appState = AppState()
    /// 桥到 NSWindow.didBecomeKeyNotification，本窗口被聚焦时把
    /// self.appState 写到 EditorAppStateRegistry —— 这样独立的 Agent
    /// 窗口（1.80.0-rc1+）通过 registry 跟随当前 editor 窗口的上下文。
    /// 用 @StateObject 持有 observer 的生命周期；deinit 时自动摘
    /// 通知。
    @StateObject private var windowFocus = WindowFocusObserver()
    @Environment(\.openWindow) private var openWindow
    let initialExternalURL: URL?
    @State private var didHandleInitialExternalURL = false

    init(initialExternalURL: URL? = nil) {
        self.initialExternalURL = initialExternalURL
    }

    var body: some View {
        ContentView()
            .environmentObject(appState)
            .focusedSceneObject(appState)
            // 菜单只订阅这份 Equatable 快照，不订阅 AppState 全量变更。
            // 详见 EditorMenuState.swift 里的说明。
            .focusedSceneValue(\.editorMenuState, appState.editorMenuState)
            .background(
                WindowAccessor { window in
                    windowFocus.attach(to: window, appState: appState)
                }
            )
            .onOpenURL { url in
                handleRuntimeExternalURL(url)
            }
            .onCompatibleChange(of: appState.tabs.count) { oldCount, newCount in
                if EditorWindowLifecyclePolicy.shouldCloseAfterTabCountChange(
                    from: oldCount,
                    to: newCount
                ) {
                    windowFocus.closeWindowWhenReady()
                }
            }
            .onAppear {
                // 注册到全局 registry —— 第一个 editor 窗口顺便会被
                // 设为 current，后面 NSWindow becomeKey 通知再做精确
                // 切换。
                EditorAppStateRegistry.shared.register(appState)
                QeWaitCoordinator.shared.track(appState)
                if !didHandleInitialExternalURL, let initialExternalURL {
                    didHandleInitialExternalURL = true
                    handleExternalURL(initialExternalURL)
                }
                // Editor 窗口从不展示无标签空态。普通新窗口和只打开
                // 文件夹的窗口都先获得一个可编辑的 Untitled 标签；后续
                // 用户关闭最后一个标签时则关闭整个 Editor 窗口。
                if appState.tabs.isEmpty {
                    appState.createNewTab()
                }
            }
            .onDisappear {
                EditorAppStateRegistry.shared.unregister(appState)
                QeWaitCoordinator.shared.untrack(appState)
                windowFocus.detach()
            }
    }

    private func handleExternalURL(_ url: URL) {
        if let fileURL = QeditorExternalURLParser.fileURL(fromOpenURL: url) {
            appState.openExternalURL(fileURL, createsMissingFileIfNeeded: true)
            return
        }

        appState.openExternalURL(url)
    }

    private func handleRuntimeExternalURL(_ url: URL) {
        guard QeditorExternalURLParser.fileURL(fromOpenURL: url) != nil else {
            handleExternalURL(url)
            return
        }

        // AppDelegate normally queued this request first. Enqueue again so
        // direct SwiftUI delivery also works, then claim whatever remains. A
        // two-second de-duplication window prevents AppKit + SwiftUI from
        // opening the same CLI path twice.
        QeditorExternalOpenRouter.shared.enqueue(url)
        for pendingURL in QeditorExternalOpenRouter.shared.drain() {
            handleExternalURL(pendingURL)
        }
    }
}

enum QeditorExternalURLParser {
    static func fileURL(fromOpenURL url: URL) -> URL? {
        if url.isFileURL {
            return url.standardizedFileURL
        }

        guard url.scheme == "qeditor",
              url.host == "open",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let path = components.queryItems?.first(where: { $0.name == "path" })?.value,
              !path.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: path).standardizedFileURL
    }
}

extension Notification.Name {
    static let qeditorExternalEditorOpenRequested = Notification.Name(
        "QeditorExternalEditorOpenRequested"
    )
}

/// Lossless bridge between AppKit URL delivery and SwiftUI scenes.
///
/// AppKit can deliver `application(_:open:)` or `application(_:openFiles:)`
/// before the default Agent scene has installed its URL handler. Keep requests
/// queued until a live scene claims them, and suppress the duplicate callback
/// SwiftUI may emit for the same URL immediately afterwards.
@MainActor
final class QeditorExternalOpenRouter {
    static let shared = QeditorExternalOpenRouter()
    static let duplicateSuppressionInterval: TimeInterval = 2

    private var pendingURLs: [URL] = []
    private var recentlySeenAt: [String: Date] = [:]

    @discardableResult
    func enqueue(_ urls: [URL], now: Date = Date()) -> Bool {
        var didEnqueue = false
        for url in urls {
            didEnqueue = enqueue(url, now: now) || didEnqueue
        }
        return didEnqueue
    }

    @discardableResult
    func enqueue(_ url: URL, now: Date = Date()) -> Bool {
        guard QeditorExternalURLParser.fileURL(fromOpenURL: url) != nil else {
            return false
        }

        let cutoff = now.addingTimeInterval(-Self.duplicateSuppressionInterval)
        recentlySeenAt = recentlySeenAt.filter { $0.value >= cutoff }

        let key = url.absoluteString
        guard recentlySeenAt[key] == nil else { return false }

        recentlySeenAt[key] = now
        pendingURLs.append(url)
        NotificationCenter.default.post(
            name: .qeditorExternalEditorOpenRequested,
            object: self
        )
        return true
    }

    func drain() -> [URL] {
        let urls = pendingURLs
        pendingURLs.removeAll(keepingCapacity: true)
        return urls
    }
}

enum InitialLaunchPolicy {
    static let plainLaunchWindowID = EditorWindowID.value

    static func shouldOpenEditor(forInitialExternalURL url: URL?) -> Bool {
        true
    }
}

enum EditorWindowLifecyclePolicy {
    static func shouldCloseAfterTabCountChange(from oldCount: Int, to newCount: Int) -> Bool {
        oldCount > 0 && newCount == 0
    }
}

/// SwiftUI ↔ AppKit 桥：从 view tree 拿到所在的 NSWindow，回调一次。
/// 用 `.background(WindowAccessor { ... })` 挂在任意 view 上。
private struct WindowAccessor: NSViewRepresentable {
    let onWindowReady: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        // view.window 在 makeNSView 阶段还没接上窗口树，下一轮 runloop
        // 才有值。async 一下。
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window {
                onWindowReady(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// 监听单个 NSWindow 的 didBecomeKey 通知，本窗口聚焦时把对应的
/// AppState 推到 EditorAppStateRegistry。@StateObject 持有它就跟着
/// WindowRootView 的生命周期；deinit 摘通知，零泄漏。
///
/// 故意**只**在 editor 窗口（这里）attach；Agent 窗口、Settings 窗口
/// 都不 attach，所以它们获焦不会污染 registry.current —— 用户切到
/// agent 窗口看 transcript 时，registry 仍然指向上一个 editor。
@MainActor
private final class WindowFocusObserver: ObservableObject {
    private var observer: NSObjectProtocol?
    private weak var window: NSWindow?
    private var shouldCloseWhenAttached = false

    func attach(to window: NSWindow, appState: AppState) {
        detach()
        self.window = window
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: .main
        ) { [weak appState, weak window] _ in
            guard let appState, let window else { return }
            Task { @MainActor in
                EditorAppStateRegistry.shared.setCurrent(appState, window: window)
            }
        }
        // 启动场景：第一个窗口创建时往往已经是 key，notification 错过了
        // 第一次。手动补一发。
        if window.isKeyWindow {
            EditorAppStateRegistry.shared.setCurrent(appState, window: window)
        }
        if shouldCloseWhenAttached {
            closeWindowWhenReady()
        }
    }

    func closeWindowWhenReady() {
        shouldCloseWhenAttached = true
        guard let window else { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, self.shouldCloseWhenAttached, let window else { return }
            self.shouldCloseWhenAttached = false
            window.performClose(nil)
        }
    }

    func detach() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        window = nil
    }

    deinit {
        // NotificationCenter.removeObserver 是 nonisolated，可以在
        // deinit 安全调用。这里兜底，防止 detach 没被显式调到。
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
