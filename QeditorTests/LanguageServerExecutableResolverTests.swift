import Foundation
import Testing
@testable import Qeditor

/// 语言服务器的可执行文件查找。
///
/// 背景：从 Dock / Finder 启动的 app 不读 `.zshrc`，拿到的是系统默认 PATH，
/// 而 gopls / rust-analyzer / npm 全局包全都装在用户目录下。曾经因此出现
/// 「终端里 gopls 好好的，双击启动的编辑器却说没装」。
@Suite
struct LanguageServerExecutableResolverTests {
    @Test("已安装的语言服务器能被解析到绝对路径")
    func resolvesInstalledServers() throws {
        // 本机一定有的：sourcekit-lsp 随 Xcode 装在 /usr/bin。
        let swift = try #require(
            LanguageServerExecutableResolver.resolve(EditorLanguageServiceRegistry.swift)
        )
        #expect(FileManager.default.isExecutableFile(atPath: swift.path))
        #expect(swift.lastPathComponent == "sourcekit-lsp")
    }

    @Test("未安装的服务器解析为 nil，而不是返回裸命令名")
    func missingServerResolvesToNil() {
        let bogus = EditorLanguageServerConfiguration(
            id: "qeditor-nonexistent-server",
            displayName: "Nonexistent",
            languages: [.php],
            executableCandidates: ["qeditor-definitely-not-installed-9F3A"],
            arguments: [],
            workspaceMarkers: [".git"],
            capabilities: [],
            installHint: "n/a"
        )
        #expect(LanguageServerExecutableResolver.resolve(bogus) == nil)
    }

    @Test("绝对路径候选直接采用，且必须真的可执行")
    func absolutePathCandidateIsUsedDirectly() {
        let existing = EditorLanguageServerConfiguration(
            id: "abs-ok", displayName: "abs", languages: [.php],
            executableCandidates: ["/bin/sh"], arguments: [],
            workspaceMarkers: [".git"], capabilities: [], installHint: ""
        )
        #expect(LanguageServerExecutableResolver.resolve(existing)?.path == "/bin/sh")

        let missing = EditorLanguageServerConfiguration(
            id: "abs-missing", displayName: "abs", languages: [.php],
            executableCandidates: ["/nonexistent/qeditor/server"], arguments: [],
            workspaceMarkers: [".git"], capabilities: [], installHint: ""
        )
        #expect(LanguageServerExecutableResolver.resolve(missing) == nil)
    }
}
