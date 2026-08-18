//
//  EditorMenuState.swift
//  Qeditor
//
//  菜单命令需要的最小状态快照。
//
//  为什么不让 `QeditorCommands` 直接用 `@FocusedObject var appState: AppState`：
//  那样菜单会订阅 AppState 的**全量** objectWillChange。AppState 里任何一个
//  @Published 变化（打字改 fileContent、10 秒一次的 git/外部文件状态轮询、
//  LSP 诊断回包……）都会让 SwiftUI 重建整棵菜单树，而 SwiftUI 重建「显示」
//  菜单时会丢掉 AppKit 自动注入的标准项 —— 表现就是菜单开着开着，
//  「显示标签页栏」「显示所有标签页」「进入全屏幕」当场消失。
//
//  换成 Equatable 的值快照走 `focusedSceneValue` 后，SwiftUI 会先做值比较，
//  只有这几个真正影响菜单可用性的字段变化时才重建 —— 而那时菜单项本来就
//  该跟着变灰/变亮，属于必要重建。
//

import SwiftUI

struct EditorMenuState: Equatable {
    var hasActiveTab = false
    var hasRootDirectory = false
    var hasOpenedFile = false
    var hasFindMatches = false
    var canShowPreview = false
    var canToggleTerminal = false
    var tabCount = 0
}

extension AppState {
    /// 当前窗口的菜单状态快照。只读取影响菜单项可用性的字段。
    var editorMenuState: EditorMenuState {
        EditorMenuState(
            hasActiveTab: activeTabID != nil,
            hasRootDirectory: rootDirectory != nil,
            hasOpenedFile: openedFileURL != nil,
            hasFindMatches: !findMatchRanges.isEmpty,
            canShowPreview: canShowPreview,
            canToggleTerminal: rootDirectory != nil || openedFileURL != nil,
            tabCount: tabs.count
        )
    }
}

private struct EditorMenuStateKey: FocusedValueKey {
    typealias Value = EditorMenuState
}

extension FocusedValues {
    var editorMenuState: EditorMenuState? {
        get { self[EditorMenuStateKey.self] }
        set { self[EditorMenuStateKey.self] = newValue }
    }
}
