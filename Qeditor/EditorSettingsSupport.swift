//
//  EditorSettingsSupport.swift
//  WillDeep
//
//  Small SwiftUI/AppKit support views used by Settings. The main
//  EditorSettingsView keeps the tab structure and settings state; this
//  file owns reusable chrome helpers and window behavior shims.
//

import SwiftUI
import AppKit
import Combine

extension View {
    @ViewBuilder
    func focusEffectDisabledCompat() -> some View {
        if #available(macOS 14.0, *) {
            focusEffectDisabled()
        } else {
            self
        }
    }

    @ViewBuilder
    func symbolPulseCompat() -> some View {
        if #available(macOS 14.0, *) {
            symbolEffect(.pulse)
        } else {
            self
        }
    }

    func onCompatibleChange<Value: Equatable>(
        of value: Value,
        perform action: @escaping (Value) -> Void
    ) -> some View {
        onChange(of: value, perform: action)
    }

    func onCompatibleChange<Value: Equatable>(
        of value: Value,
        perform action: @escaping (Value, Value) -> Void
    ) -> some View {
        modifier(CompatibleChangeModifier(value: value, action: action))
    }

    func settingsFocusDisabled() -> some View {
        focusable(false)
            .focusEffectDisabledCompat()
    }
}

private struct CompatibleChangeModifier<Value: Equatable>: ViewModifier {
    let value: Value
    let action: (Value, Value) -> Void

    @State private var previousValue: Value?

    func body(content: Content) -> some View {
        content
            .onAppear {
                previousValue = value
            }
            .onChange(of: value, perform: handleChange)
    }

    private func handleChange(_ newValue: Value) {
        let oldValue = previousValue ?? newValue
        previousValue = newValue
        action(oldValue, newValue)
    }
}

enum EditorSettingsTab: Hashable, CaseIterable {
    case updates
    case editing
    case typography
    case appearance
    case workspace
    case terminal

    /// 设置窗口里应当可达的全部页签，用于「每个页恰好属于一个分组」的断言。
    static let allSettingsTabs: [EditorSettingsTab] = allCases
}

extension EditorSettingsTab {
    /// Top-level group this pane lives under. The Settings window used to
    /// show all 16 panes as flat tabs (cramped, labels truncated); they're
    /// now bucketed into a handful of groups with a second-level segmented
    /// picker. Keeping all 16 cases intact means existing deep-links
    /// (e.g. `selectedTab = .mobileGateway`) still resolve to the right group.
    var group: SettingsGroup {
        switch self {
        case .updates: return .general
        // Everything that shapes the editor itself lives under one Editor tab.
        case .editing, .typography, .appearance, .workspace: return .editor
        case .terminal: return .terminal
        }
    }

    /// Short label for the second-level segmented picker — reuses the
    /// existing per-pane menu titles so nothing new needs translating.
    var shortTitle: String {
        switch self {
        case .updates: return L10n.Settings.tabUpdates
        case .editing: return L10n.Settings.tabEditing
        case .typography: return L10n.Settings.tabTypography
        case .appearance: return L10n.Settings.tabAppearance
        case .workspace: return L10n.Settings.tabWorkspace
        case .terminal: return L10n.Settings.tabTerminal
        }
    }
}

/// Top-level Settings groupings. Each becomes one tab in the Settings window;
/// groups with more than one pane render a second-level segmented picker.
enum SettingsGroup: Hashable, Identifiable {
    case editor
    case terminal
    case general

    static let allCases: [Self] = [
        .editor,
        .terminal,
        .general,
    ]

    var id: Self { self }

    /// Panes in display order. Drives both the segmented picker and which
    /// pane a freshly-selected group falls back to.
    var tabs: [EditorSettingsTab] {
        switch self {
        case .general: return [.updates]
        case .editor: return [.editing, .appearance, .typography, .workspace]
        case .terminal: return [.terminal]
        }
    }

    var title: String {
        switch self {
        case .general: return L10n.Settings.tabUpdates
        case .editor: return L10n.Settings.groupEditor
        case .terminal: return L10n.Settings.groupTerminal
        }
    }

    var icon: String {
        switch self {
        case .general: return "arrow.triangle.2.circlepath"
        case .editor: return "pencil.line"
        case .terminal: return "rectangle.bottomthird.inset.filled"
        }
    }
}

@MainActor
final class EditorSettingsNavigation: ObservableObject {
    static let shared = EditorSettingsNavigation()

    @Published var selectedTab: EditorSettingsTab = .editing
    @Published var someIMBrowserLoginAutogenerateRequestID: UUID?
    private var fallbackSettingsWindowController: NSWindowController?

    private init() {}

    func open(_ tab: EditorSettingsTab, appState: AppState? = nil) {
        selectedTab = tab
        openFallbackSettingsWindow(appState: appState)
        DispatchQueue.main.async { [weak self] in
            self?.selectedTab = tab
        }
    }

    /// Open the settings window without changing the selected tab — used
    /// by the Agent status-bar gear so it lands on whatever section the
    /// user last had open.
    func openWindow(appState: AppState? = nil) {
        if NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        openFallbackSettingsWindow(appState: appState)
    }

    private func openFallbackSettingsWindow(appState: AppState?) {
        if let window = fallbackSettingsWindowController?.window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let state = appState ?? AppState()
        let content = EditorSettingsView()
            .environmentObject(state)
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = L10n.Settings.windowTitle
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.contentMinSize = NSSize(width: 760, height: 560)
        window.setContentSize(NSSize(width: 920, height: 700))
        window.center()
        window.isReleasedWhenClosed = false

        let controller = NSWindowController(window: window)
        fallbackSettingsWindowController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsKeyboardShortcutHandler: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.view = nsView
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        weak var view: NSView?
        private var monitor: Any?

        func attach(to view: NSView) {
            self.view = view
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handle(event) ?? event
            }
        }

        func removeMonitor() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window = view?.window,
                  event.window === window,
                  event.charactersIgnoringModifiers?.lowercased() == "w" else {
                return event
            }

            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard modifiers.contains(.option) || modifiers.contains(.command) else {
                return event
            }

            window.performClose(nil)
            return nil
        }
    }
}

/// Secret field that toggles between SecureField (dots) and TextField
/// (revealed) via an eye button. Lets the user verify a pasted API key
/// without re-typing it. The reveal state lives in the view and is never
/// persisted, so closing Settings re-hides the key by default.
struct RevealableSecretField: View {
    @Binding var text: String
    let placeholder: String
    let onCommit: () -> Void

    @State private var isRevealed: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if isRevealed {
                    TextField(placeholder, text: $text, onCommit: onCommit)
                } else {
                    SecureField(placeholder, text: $text, onCommit: onCommit)
                }
            }
            .textFieldStyle(.roundedBorder)
            .disableAutocorrection(true)

            Button {
                isRevealed.toggle()
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(isRevealed ? L10n.Settings.Provider.hideKey : L10n.Settings.Provider.showKey)
        }
    }
}

/// SwiftUI's `Settings { }` scene installs an `NSPanel` whose default
/// styleMask omits `.resizable`, so the user can't drag the corners
/// even after the SwiftUI view advertises `maxWidth: .infinity`. We
/// reach into the host window once it's available and add the
/// resizable + miniaturizable + zoom bits, drop the contentMaxSize
/// cap, and give it a sensible content min size.
struct SettingsWindowResizableEnforcer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        EnforcerView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { Self.apply(to: nsView.window) }
    }

    /// `viewDidMoveToWindow` fires exactly when the view is attached to the
    /// host NSPanel, so `window` is guaranteed non-nil there. The previous
    /// one-shot `DispatchQueue.main.async` in makeNSView could run before the
    /// view had a window and then silently no-op — leaving the panel stuck at
    /// its default non-resizable styleMask (the "can't drag the corners" bug).
    private final class EnforcerView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            SettingsWindowResizableEnforcer.apply(to: window)
        }
    }

    fileprivate static func apply(to window: NSWindow?) {
        guard let window else { return }
        var mask = window.styleMask
        mask.insert(.resizable)
        mask.insert(.miniaturizable)
        mask.insert(.closable)
        mask.insert(.titled)
        window.styleMask = mask
        window.contentMinSize = NSSize(width: 760, height: 560)
        window.contentMaxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                       height: CGFloat.greatestFiniteMagnitude)
        window.isMovableByWindowBackground = false
        window.title = L10n.Settings.windowTitle
        window.standardWindowButton(.zoomButton)?.isEnabled = true
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = true
    }
}
