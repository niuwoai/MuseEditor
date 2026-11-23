import Foundation
import Testing
@testable import Qeditor

@Suite(.serialized)
struct QeditorPreferencesTests {
    @Test("hosted tests isolate preferences in Debug and Release")
    @MainActor
    func testPreferenceDomainIsIsolated() {
        let defaults = QeditorPreferences.defaults
        #expect(defaults !== UserDefaults.standard)
        #expect(EditorSettingsStore.storageDefaults === defaults)
        #expect(QeditorPreferences.testDataDirectory != nil)
        #expect(TerminalShortcutStore.directory.deletingLastPathComponent() == QeditorPreferences.testDataDirectory)
        let key = "qeditor.preference-isolation-test.\(UUID().uuidString)"
        defer { defaults.removeObject(forKey: key) }
        defaults.set("fixture", forKey: key)
        #expect(defaults.string(forKey: key) == "fixture")
        #expect(UserDefaults.standard.object(forKey: key) == nil)
    }

    @Test("recent items and terminal settings share the isolated test domain")
    @MainActor
    func testStoresUseIsolatedDomain() {
        let originalFiles = RecentItemsStore.loadFiles()
        let originalTerminal = EditorTerminalSettingsStore.load()
        defer {
            RecentItemsStore.saveFiles(originalFiles)
            EditorTerminalSettingsStore.save(originalTerminal)
        }
        let url = URL(fileURLWithPath: "/qeditor-generated-preference-fixture.swift")
        RecentItemsStore.saveFiles([url])
        #expect(QeditorPreferences.defaults.stringArray(forKey: "com.willdeep.recentFiles.v1") == [url.path])
        var terminal = EditorTerminalSettings.default
        terminal.fontSize = originalTerminal.fontSize == 14 ? 15 : 14
        EditorTerminalSettingsStore.save(terminal)
        #expect(EditorTerminalSettingsStore.load().fontSize == terminal.fontSize)
    }
}
