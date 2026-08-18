import AppKit
import Foundation
import Testing
@testable import Qeditor

/// 标签切换时正文必须原样回来。
///
/// 回归背景：`updateNSView` 曾用「最近发布过的文本哈希」识别 SwiftUI 的滞后回声，
/// 但没有在换文档时清空这份历史。切回标签 A 时，A 的正文因为此前被发布过而命中
/// 哈希，被判成回声，于是拿 `textView.string`（当时显示的是标签 B）当作源去应用，
/// B 的内容覆盖了 A，再被 textDidChange 写回 A 的 tab 模型 —— A 的代码就没了。
@Suite(.serialized)
@MainActor
struct TabSwitchContentIntegrityTests {
    @Test("来回切换标签后，两个标签的正文都不丢")
    func switchingBackAndForthKeepsBothTabContents() {
        let appState = AppState()
        appState.tabs = []
        appState.activeTabID = nil

        appState.createNewTab()
        let firstID = try! #require(appState.activeTabID)
        appState.fileContent = "AAA-first-tab"

        appState.createNewTab()
        let secondID = try! #require(appState.activeTabID)
        appState.fileContent = "BBB-second-tab"

        _ = appState.activateTab(id: firstID)
        #expect(appState.fileContent == "AAA-first-tab")
        #expect(appState.tabs.first { $0.id == firstID }?.content == "AAA-first-tab")

        _ = appState.activateTab(id: secondID)
        #expect(appState.fileContent == "BBB-second-tab")

        _ = appState.activateTab(id: firstID)
        #expect(appState.fileContent == "AAA-first-tab")
        #expect(appState.tabs.first { $0.id == secondID }?.content == "BBB-second-tab")
    }

    @Test("内容相同的两个标签互切也不会串味")
    func identicalContentTabsStaySeparate() {
        let appState = AppState()
        appState.tabs = []
        appState.activeTabID = nil

        appState.createNewTab()
        let firstID = try! #require(appState.activeTabID)
        appState.fileContent = "same-text"

        appState.createNewTab()
        let secondID = try! #require(appState.activeTabID)
        appState.fileContent = "same-text"

        // 第二个标签改掉，第一个必须不受影响 —— 哈希相同正是回声误判的温床。
        appState.fileContent = "second-only"

        _ = appState.activateTab(id: firstID)
        #expect(appState.fileContent == "same-text")

        _ = appState.activateTab(id: secondID)
        #expect(appState.fileContent == "second-only")
        #expect(appState.tabs.first { $0.id == firstID }?.content == "same-text")
    }
}
