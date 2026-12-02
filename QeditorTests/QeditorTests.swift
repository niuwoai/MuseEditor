//
//  QeditorTests.swift
//  QeditorTests
//
//  Created by rocky on 2026/5/27.
//

import Testing
import Foundation
import CoreGraphics
import Combine
@testable import Qeditor

@Suite(.serialized)
struct QeditorCoreTests {
    /// Wipes the shared `UserDefaults` keys that AppState persists into so
    /// each test starts from a clean slate. swift-testing builds a fresh
    /// instance of this struct per test, so `init()` doubles as the
    /// per-test `setUp`. Use the same actor as the preference stores so
    /// a reset cannot interleave with another test's synchronous assertions.
    @MainActor
    init() {
        let keys = [
            "com.willdeep.recentFiles.v1",
            "com.willdeep.recentFolders.v1",
            "com.willdeep.session.v1",
            "com.willdeep.terminalShortcuts.v1"
        ]
        for key in keys {
            QeditorPreferences.defaults.removeObject(forKey: key)
        }
    }

    // Editor core behavior tests live in EditorCoreBehaviorTests.swift.

    @Test("git baseline detection remains available for recovery diagnostics")
    func testRecoverableGitBaselineDetection() throws {
        #expect(AppState.findGitRepositoryRoot(startingAt: URL(fileURLWithPath: "/")) == nil)

        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("qeditor_git_baseline_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        #expect(!AppState.hasRecoverableGitBaseline(startingAt: workspace))
        #expect(AppState.runGitCommand(arguments: ["init"], in: workspace).succeeded)
        #expect(!AppState.hasRecoverableGitBaseline(startingAt: workspace))

        #expect(AppState.runGitCommand(
            arguments: ["config", "user.email", "tests@example.invalid"],
            in: workspace
        ).succeeded)
        #expect(AppState.runGitCommand(
            arguments: ["config", "user.name", "Qeditor Tests"],
            in: workspace
        ).succeeded)
        try "baseline\n".write(
            to: workspace.appendingPathComponent("README.md"),
            atomically: true,
            encoding: .utf8
        )
        #expect(AppState.runGitCommand(arguments: ["add", "README.md"], in: workspace).succeeded)
        #expect(AppState.runGitCommand(arguments: ["commit", "-m", "baseline"], in: workspace).succeeded)
        #expect(AppState.hasRecoverableGitBaseline(startingAt: workspace))
    }

}
