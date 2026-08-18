//
//  GitWorktreeCoreTests.swift
//  QeditorCoreTests
//
//  Git status parsing and worktree lifecycle tests split from
//  QeditorTests.swift so the main regression suite stays easier to scan.
//

import Testing
import Foundation
@testable import Qeditor

@Suite(.serialized)
struct GitWorktreeCoreTests {
    private enum TestError: Error {
        case gitFailed(String)
    }

    private func requireGit(_ arguments: [String], in directory: URL) throws {
        let result = AppState.runGitCommand(arguments: arguments, in: directory)
        guard result.succeeded else {
            throw TestError.gitFailed(result.userMessage)
        }
    }

    @Test("git porcelain status maps common file states")
    func testGitPorcelainStatusMapping() {
        let entries = AppState.parseGitStatusPorcelain(
            """
             M Sources/App.swift
            ?? Notes/todo.md
            A  Sources/NewFile.swift
             D Sources/Removed.swift
            R  Old.swift -> Sources/Renamed.swift
            ?? Assets/
            """
        )

        #expect(entries["Sources/App.swift"] == .modified)
        #expect(entries["Notes/todo.md"] == .untracked)
        #expect(entries["Sources/NewFile.swift"] == .added)
        #expect(entries["Sources/Removed.swift"] == .deleted)
        #expect(entries["Sources/Renamed.swift"] == .renamed)
        #expect(entries["Assets"] == .untracked)
    }

    @Test("git repository status returns folder marker when child changed")
    func testGitRepositoryStatusFolderMarker() {
        let root = URL(fileURLWithPath: "/tmp/willdeep-git-root")
        let status = GitRepositoryStatus(
            repositoryRoot: root,
            branchName: "main",
            entries: ["Sources/App.swift": .modified]
        )

        #expect(status.kind(for: root.appendingPathComponent("Sources")) == .modified)
        #expect(status.kind(for: root.appendingPathComponent("Sources/App.swift")) == .modified)
        #expect(status.kind(for: root.appendingPathComponent("README.md")) == nil)
    }

    @Test("initial workspace status summarizes untracked directories")
    func testLightweightInitialGitStatus() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("willdeep_git_status_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let generated = root.appendingPathComponent("generated/deep")
        try FileManager.default.createDirectory(at: generated, withIntermediateDirectories: true)
        try Data("one".utf8).write(to: generated.appendingPathComponent("one.txt"))
        try Data("two".utf8).write(to: generated.appendingPathComponent("two.txt"))
        try requireGit(["init"], in: root)

        let summary = AppState.loadGitStatus(for: root, enumerateUntrackedFiles: false)
        let detailed = AppState.loadGitStatus(for: root, enumerateUntrackedFiles: true)

        #expect(summary.entries == ["generated": .untracked])
        #expect(detailed.entries.keys.contains("generated/deep/one.txt"))
        #expect(detailed.entries.keys.contains("generated/deep/two.txt"))
    }

    @Test("git repository status aggregates folder markers deterministically")
    func testGitRepositoryStatusFolderMarkerPriority() {
        let root = URL(fileURLWithPath: "/tmp/willdeep-git-root")
        let status = GitRepositoryStatus(
            repositoryRoot: root,
            branchName: "main",
            entries: [
                "icons/new.svg": .untracked,
                "icons/removed.svg": .deleted,
                "icons/changed.svg": .modified,
            ]
        )

        #expect(status.kind(for: root.appendingPathComponent("icons")) == .deleted)
    }

    @Test("git C-quoted path with octal-escaped CJK bytes decodes to UTF-8")
    func testUnquoteGitPathDecodesCJK() {
        // git 默认 core.quotePath=true 把「重启.md」输出成
        // "docs/\351\207\215\345\220\257.md"(重=E9 87 8D,启=E5 90 AF)。
        #expect(AppState.unquoteGitPath(#""docs/\351\207\215\345\220\257.md""#) == "docs/重启.md")
        // 含转义字符的常规情况
        #expect(AppState.unquoteGitPath(#""a\tb\\c\"d.md""#) == "a\tb\\c\"d.md")
        // 未加引号的路径原样返回(加了 core.quotePath=false 后的常态)
        #expect(AppState.unquoteGitPath("docs/重启.md") == "docs/重启.md")
        #expect(AppState.unquoteGitPath("Qeditor/AppState.swift") == "Qeditor/AppState.swift")
    }
}
