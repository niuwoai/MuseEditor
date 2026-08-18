import Foundation
import Testing
@testable import Qeditor

@Suite
struct LanguageServiceRegistryTests {
    @Test("注册表覆盖预期的语言，且一种语言只由一个 server 接管")
    func registryCoversExpectedLanguages() {
        let expected: Set<Language> = [
            .swift, .go, .typescript, .javascript,
            .rust, .python, .ruby, .java, .kotlin, .shell,
        ]
        let registered = EditorLanguageServiceRegistry.all
            .reduce(into: Set<Language>()) { $0.formUnion($1.languages) }
        #expect(registered == expected)

        // configuration(for:) 取的是第一个匹配项，重复注册会让后者永远不生效。
        var seen: Set<Language> = []
        for configuration in EditorLanguageServiceRegistry.all {
            for language in configuration.languages {
                #expect(!seen.contains(language), "\(language) 被多个 server 重复接管")
                seen.insert(language)
            }
        }
    }

    @Test("每种语言都能解析到配置并给出可执行的命令行")
    func everyLanguageResolvesToARunnableCommand() {
        for configuration in EditorLanguageServiceRegistry.all {
            #expect(!configuration.executableCandidates.isEmpty)
            #expect(!configuration.workspaceMarkers.isEmpty)
            #expect(!configuration.installHint.isEmpty)

            let command = configuration.commandLine()
            #expect(command.first == configuration.executableCandidates.first)

            for language in configuration.languages {
                #expect(EditorLanguageServiceRegistry.isFirstStageIDELanguage(language))
                #expect(EditorLanguageServiceRegistry.configuration(for: language)?.id == configuration.id)
            }
        }
    }

    @Test("启动参数与所选 server 匹配")
    func launchArgumentsMatchTheChosenServer() {
        // arguments 是整条配置共享的，多候选混用会让其中一方起不来 —— 这几条
        // 是各自 server 唯一正确的启动方式，改动时必须一起改。
        #expect(EditorLanguageServiceRegistry.python.commandLine() == ["pyright-langserver", "--stdio"])
        #expect(EditorLanguageServiceRegistry.ruby.commandLine() == ["ruby-lsp"])
        #expect(EditorLanguageServiceRegistry.bash.commandLine() == ["bash-language-server", "start"])
        #expect(EditorLanguageServiceRegistry.rust.commandLine() == ["rust-analyzer"])
        #expect(
            EditorLanguageServiceRegistry.typescriptJavaScript.commandLine()
                == ["typescript-language-server", "--stdio"]
        )
    }

    @Test("工作区根按各语言的工程标记向上查找")
    func workspaceRootUsesLanguageMarkers() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("qeditor_lsp_root_\(UUID().uuidString)", isDirectory: true)
        let nested = base.appendingPathComponent("src/deep", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try "".write(to: base.appendingPathComponent("Cargo.toml"), atomically: true, encoding: .utf8)
        let file = nested.appendingPathComponent("main.rs")
        try "fn main() {}".write(to: file, atomically: true, encoding: .utf8)

        let root = EditorLanguageServiceRegistry.workspaceRoot(
            for: file,
            language: .rust,
            explicitRoot: nil
        )
        #expect(root.standardizedFileURL.path == base.standardizedFileURL.path)
    }
}
