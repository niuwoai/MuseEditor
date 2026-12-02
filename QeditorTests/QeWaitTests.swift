//
//  QeWaitTests.swift
//  QeditorTests
//
//  `qe -w` 的路径规范化、票据格式、放行判定与编辑器侧协调器。
//

import Testing
import Foundation
@testable import Qeditor

@Suite(.serialized)
struct QeWaitTests {
    private static let me: pid_t = 1_000
    private static let otherEditor: pid_t = 2_000
    private static let client: pid_t = 3_000

    private func makeTempDirectory(_ label: String) throws -> URL {
        // 刻意经由 /tmp（→ /private/tmp 的符号链接）构造，覆盖最常见的不一致。
        let url = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("qeditor-qe-wait-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func alive(_ pids: Set<pid_t>) -> (pid_t) -> Bool {
        { pids.contains($0) }
    }

    // MARK: - Path canonicalization

    @Test("canonical path resolves /tmp and /var to /private")
    func canonicalPathResolvesPrivateSymlinks() {
        #expect(QeWaitPath.canonicalPath("/tmp") == "/private/tmp")
        #expect(QeWaitPath.canonicalPath("/var") == "/private/var")
        #expect(QeWaitPath.canonicalPath("/private/tmp") == "/private/tmp")
    }

    @Test("canonical path keeps missing trailing components")
    func canonicalPathForMissingFile() {
        let missing = "/tmp/qeditor-missing-\(UUID().uuidString)/sub/new.md"
        let canonical = QeWaitPath.canonicalPath(missing)
        #expect(canonical.hasPrefix("/private/tmp/qeditor-missing-"))
        #expect(canonical.hasSuffix("/sub/new.md"))
    }

    @Test("canonical path resolves user symlinks, dot segments and case")
    func canonicalPathResolvesSymlinksAndCase() throws {
        let directory = try makeTempDirectory("canonical")
        defer { try? FileManager.default.removeItem(at: directory) }

        let realDirectory = directory.appendingPathComponent("Real", isDirectory: true)
        try FileManager.default.createDirectory(at: realDirectory, withIntermediateDirectories: true)
        let file = realDirectory.appendingPathComponent("Commit.md")
        try Data("x".utf8).write(to: file)
        let link = directory.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realDirectory)

        let expected = QeWaitPath.canonicalPath(file.path)
        #expect(expected.hasPrefix("/private/tmp/"))
        #expect(QeWaitPath.canonicalPath(link.appendingPathComponent("Commit.md").path) == expected)
        #expect(QeWaitPath.canonicalPath(directory.path + "/Real/../Real/./Commit.md") == expected)
        // APFS 默认大小写不敏感：realpath(3) 会修正成磁盘上的写法。
        #expect(QeWaitPath.canonicalPath(directory.path + "/real/commit.md") == expected)
    }

    // MARK: - Ticket format

    @Test("ticket round-trips and tolerates '=' in paths")
    func ticketRoundTrip() {
        let ticket = QeWaitTicket(path: "/private/tmp/a=b.md", clientPID: 42, editorPID: 7, isOpened: true)
        #expect(QeWaitTicket.parse(ticket.serialized()) == ticket)

        let fromShell = QeWaitTicket.parse("path=/private/tmp/x.md\nclient=99\n")
        #expect(fromShell == QeWaitTicket(path: "/private/tmp/x.md", clientPID: 99))
        #expect(QeWaitTicket.parse("client=1\n") == nil)
        #expect(QeWaitTicket.parse("") == nil)
    }

    // MARK: - Matcher

    @Test("unclaimed ticket is acknowledged, then armed once the file is open")
    func matcherAcknowledgesAndArms() {
        let ticket = QeWaitTicket(path: "/private/tmp/x.md", clientPID: Self.client)
        let liveness = alive([Self.client, Self.me])

        let acknowledged = QeWaitMatcher.action(for: ticket, openPaths: [], currentPID: Self.me, isProcessAlive: liveness)
        #expect(acknowledged == .update(QeWaitTicket(path: "/private/tmp/x.md", clientPID: Self.client, editorPID: Self.me)))

        let armed = QeWaitMatcher.action(for: ticket, openPaths: ["/private/tmp/x.md"], currentPID: Self.me, isProcessAlive: liveness)
        #expect(armed == .update(QeWaitTicket(path: "/private/tmp/x.md", clientPID: Self.client, editorPID: Self.me, isOpened: true)))
    }

    @Test("acknowledged but not yet opened ticket is kept, not released")
    func matcherKeepsUnopenedTicket() {
        let ticket = QeWaitTicket(path: "/private/tmp/x.md", clientPID: Self.client, editorPID: Self.me)
        let action = QeWaitMatcher.action(for: ticket, openPaths: [], currentPID: Self.me, isProcessAlive: alive([Self.client, Self.me]))
        #expect(action == .keep)
    }

    @Test("armed ticket is released when its document closes")
    func matcherReleasesClosedDocument() {
        let ticket = QeWaitTicket(path: "/private/tmp/x.md", clientPID: Self.client, editorPID: Self.me, isOpened: true)
        let liveness = alive([Self.client, Self.me])

        #expect(QeWaitMatcher.action(for: ticket, openPaths: ["/private/tmp/x.md"], currentPID: Self.me, isProcessAlive: liveness) == .keep)
        #expect(QeWaitMatcher.action(for: ticket, openPaths: ["/private/tmp/other.md"], currentPID: Self.me, isProcessAlive: liveness) == .release)
    }

    @Test("ticket path written via /tmp matches the canonical open path")
    func matcherCanonicalizesTicketPath() {
        let ticket = QeWaitTicket(path: "/tmp/x.md", clientPID: Self.client, editorPID: Self.me)
        let action = QeWaitMatcher.action(for: ticket, openPaths: ["/private/tmp/x.md"], currentPID: Self.me, isProcessAlive: alive([Self.client, Self.me]))
        #expect(action == .update(QeWaitTicket(path: "/tmp/x.md", clientPID: Self.client, editorPID: Self.me, isOpened: true)))
    }

    @Test("dead client tickets are garbage-collected")
    func matcherCollectsDeadClient() {
        let ticket = QeWaitTicket(path: "/private/tmp/x.md", clientPID: Self.client, editorPID: Self.me, isOpened: true)
        let action = QeWaitMatcher.action(for: ticket, openPaths: ["/private/tmp/x.md"], currentPID: Self.me, isProcessAlive: alive([Self.me]))
        #expect(action == .release)
    }

    @Test("tickets owned by another live Qeditor are left alone; dead owners are taken over")
    func matcherRespectsOtherEditors() {
        let ticket = QeWaitTicket(path: "/private/tmp/x.md", clientPID: Self.client, editorPID: Self.otherEditor, isOpened: true)

        let otherAlive = QeWaitMatcher.action(for: ticket, openPaths: [], currentPID: Self.me, isProcessAlive: alive([Self.client, Self.me, Self.otherEditor]))
        #expect(otherAlive == .keep)

        let otherDead = QeWaitMatcher.action(for: ticket, openPaths: ["/private/tmp/x.md"], currentPID: Self.me, isProcessAlive: alive([Self.client, Self.me]))
        #expect(otherDead == .update(QeWaitTicket(path: "/private/tmp/x.md", clientPID: Self.client, editorPID: Self.me, isOpened: true)))

        // 接管时文件没开着：回到未上膛状态，不能直接放行。
        let otherDeadClosed = QeWaitMatcher.action(for: ticket, openPaths: [], currentPID: Self.me, isProcessAlive: alive([Self.client, Self.me]))
        #expect(otherDeadClosed == .update(QeWaitTicket(path: "/private/tmp/x.md", clientPID: Self.client, editorPID: Self.me)))
    }

    @Test("termination releases own and unclaimed tickets only")
    func terminationRelease() {
        let liveness = alive([Self.client, Self.me, Self.otherEditor])
        let unclaimed = QeWaitTicket(path: "/a", clientPID: Self.client)
        let mine = QeWaitTicket(path: "/a", clientPID: Self.client, editorPID: Self.me, isOpened: true)
        let other = QeWaitTicket(path: "/a", clientPID: Self.client, editorPID: Self.otherEditor)
        let deadOther = QeWaitTicket(path: "/a", clientPID: Self.client, editorPID: 9_999)

        #expect(QeWaitMatcher.shouldReleaseOnTermination(unclaimed, currentPID: Self.me, isProcessAlive: liveness))
        #expect(QeWaitMatcher.shouldReleaseOnTermination(mine, currentPID: Self.me, isProcessAlive: liveness))
        #expect(!QeWaitMatcher.shouldReleaseOnTermination(other, currentPID: Self.me, isProcessAlive: liveness))
        #expect(QeWaitMatcher.shouldReleaseOnTermination(deadOther, currentPID: Self.me, isProcessAlive: liveness))
    }

    @Test("open paths include tab files and the window root directory")
    func openPathsIncludeRoot() {
        let paths = QeWaitMatcher.openPaths(
            tabURLs: [URL(fileURLWithPath: "/tmp/a.md")],
            rootDirectory: URL(fileURLWithPath: "/tmp", isDirectory: true)
        )
        #expect(paths == ["/private/tmp/a.md", "/private/tmp"])
    }

    @Test("process liveness probe")
    func processLiveness() {
        #expect(QeWaitMatcher.isProcessAlive(getpid()))
        #expect(!QeWaitMatcher.isProcessAlive(0))
        #expect(!QeWaitMatcher.isProcessAlive(-1))
    }

    // MARK: - Coordinator against real ticket files

    @MainActor
    private func writeTicket(_ ticket: QeWaitTicket, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("\(UUID().uuidString).\(QeWaitTicket.fileExtension)")
        try Data(ticket.serialized().utf8).write(to: url)
        return url
    }

    private func readTicket(_ url: URL) -> QeWaitTicket? {
        (try? String(contentsOf: url, encoding: .utf8)).flatMap(QeWaitTicket.parse)
    }

    @Test("coordinator arms on open and releases every waiter when the tab closes")
    @MainActor
    func coordinatorLifecycle() throws {
        let workspace = try makeTempDirectory("workspace")
        let ticketDirectory = try makeTempDirectory("tickets")
        defer {
            try? FileManager.default.removeItem(at: workspace)
            try? FileManager.default.removeItem(at: ticketDirectory)
        }
        let file = workspace.appendingPathComponent("COMMIT_EDITMSG")
        let other = workspace.appendingPathComponent("other.md")
        try Data("msg".utf8).write(to: file)
        try Data("other".utf8).write(to: other)

        let pid = getpid()
        let coordinator = QeWaitCoordinator(directory: ticketDirectory, currentPID: pid)
        coordinator.start()

        // 两个 qe 等同一个文件（一个经 /tmp 写、一个经 /private/tmp 写），另一个等别的文件。
        let first = try writeTicket(QeWaitTicket(path: file.path, clientPID: pid), in: ticketDirectory)
        let second = try writeTicket(QeWaitTicket(path: QeWaitPath.canonicalPath(file.path), clientPID: pid), in: ticketDirectory)
        let unrelated = try writeTicket(QeWaitTicket(path: other.path, clientPID: pid), in: ticketDirectory)
        coordinator.reconcile()
        #expect(readTicket(first)?.editorPID == pid)
        #expect(readTicket(first)?.isOpened == false)

        let state = AppState()
        coordinator.track(state)
        state.openExternalURL(file)
        state.openExternalURL(other)
        #expect(readTicket(first)?.isOpened == true)
        #expect(readTicket(second)?.isOpened == true)
        #expect(readTicket(unrelated)?.isOpened == true)

        let fileTab = try #require(state.tabs.first { QeWaitPath.canonicalPath($0.url.path) == QeWaitPath.canonicalPath(file.path) })
        state.closeTab(id: fileTab.id)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(!FileManager.default.fileExists(atPath: second.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))

        // 关窗（untrack）等同于关闭它里面的全部文档。
        coordinator.untrack(state)
        #expect(!FileManager.default.fileExists(atPath: unrelated.path))
    }

    @Test("wait ticket tracks an unsaved draft before and after its first save", arguments: [false, true])
    @MainActor
    func waitForNewFileDraft(save: Bool) throws {
        let directory = try makeTempDirectory("new-draft-wait")
        defer { try? FileManager.default.removeItem(at: directory) }
        let ticketDirectory = directory.appendingPathComponent("tickets", isDirectory: true)
        let file = directory.appendingPathComponent("new #+%.md")
        let pid = getpid()
        let coordinator = QeWaitCoordinator(directory: ticketDirectory, currentPID: pid)
        coordinator.start()
        let ticket = try writeTicket(QeWaitTicket(path: file.path, clientPID: pid), in: ticketDirectory)
        let state = AppState()
        coordinator.track(state)

        state.openExternalURL(file, opensMissingFileAsDraft: true)
        #expect(readTicket(ticket)?.isOpened == true)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        if save {
            state.fileContent = "first save\n"
            state.isEdited = true
            #expect(state.saveCurrentFile())
            #expect(readTicket(ticket)?.isOpened == true)
        }
        state.closeActiveTab()
        #expect(!FileManager.default.fileExists(atPath: ticket.path))
        #expect(FileManager.default.fileExists(atPath: file.path) == save)
    }

    @Test("coordinator releases pending waiters on termination")
    @MainActor
    func coordinatorTermination() throws {
        let ticketDirectory = try makeTempDirectory("terminate")
        defer { try? FileManager.default.removeItem(at: ticketDirectory) }

        let pid = getpid()
        let coordinator = QeWaitCoordinator(directory: ticketDirectory, currentPID: pid)
        coordinator.start()
        let pending = try writeTicket(QeWaitTicket(path: "/private/tmp/never-opened.md", clientPID: pid), in: ticketDirectory)
        coordinator.reconcile()
        #expect(FileManager.default.fileExists(atPath: pending.path))

        coordinator.releaseAllForTermination()
        #expect(!FileManager.default.fileExists(atPath: pending.path))
    }

    // MARK: - Shell script

    @Test("fresh installs create only me and expose its wait usage")
    func freshCommandLineInstallation() throws {
        let directory = try makeTempDirectory("fresh-cli")
        defer { try? FileManager.default.removeItem(at: directory) }
        let appURL = URL(fileURLWithPath: "/Applications/MuseEditor.app")
        #expect(CommandLineToolInstaller.installState(appBundleURL: appURL, directory: directory, searchPath: "") == .notInstalled)
        try CommandLineToolInstaller.refreshExistingInstallation(appBundleURL: appURL, directory: directory, searchPath: "")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        try CommandLineToolInstaller.install(appBundleURL: appURL, directory: directory, searchPath: "")
        try CommandLineToolInstaller.install(appBundleURL: appURL, directory: directory, searchPath: "")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["me"])
        #expect(CommandLineToolInstaller.installState(appBundleURL: appURL, directory: directory, searchPath: "") == .installed)

        let process = Process()
        let stderr = Pipe()
        process.executableURL = directory.appendingPathComponent("me")
        process.arguments = ["--wait"]
        process.standardError = stderr
        try process.run()
        let message = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 2)
        #expect(message == "usage: me -w <file>...\n")
    }

    @Test("upgrades an owned muse-editor without creating a qe entry")
    func upgradesMuseEditorCommand() throws {
        let directory = try makeTempDirectory("muse-editor-migration")
        defer { try? FileManager.default.removeItem(at: directory) }
        let appURL = URL(fileURLWithPath: "/Applications/MuseEditor.app")
        let oldAppURL = URL(fileURLWithPath: "/tmp/MuseEditor.app")
        let previous = directory.appendingPathComponent("muse-editor")
        try CommandLineToolInstaller.scriptContent(appBundleURL: oldAppURL).write(to: previous, atomically: true, encoding: .utf8)

        try CommandLineToolInstaller.refreshExistingInstallation(appBundleURL: appURL, directory: directory, searchPath: "")
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)) == ["me", "muse-editor"])
        #expect(try String(contentsOf: previous, encoding: .utf8) == CommandLineToolInstaller.scriptContent(appBundleURL: appURL))
        #expect(FileManager.default.isExecutableFile(atPath: previous.path))
        #expect(CommandLineToolInstaller.installState(appBundleURL: appURL, directory: directory, searchPath: "") == .installed)
    }

    @Test("an executable me elsewhere on PATH blocks installation without breaking the older command")
    func preservesAnotherCommandOnPath() throws {
        let directory = try makeTempDirectory("muse-editor-conflict")
        defer { try? FileManager.default.removeItem(at: directory) }
        let competingDirectory = directory.appendingPathComponent("other-bin", isDirectory: true)
        try FileManager.default.createDirectory(at: competingDirectory, withIntermediateDirectories: false)
        let competingCommand = competingDirectory.appendingPathComponent("me")
        let foreignScript = "#!/bin/zsh\nprint foreign"
        try foreignScript.write(to: competingCommand, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: competingCommand.path)
        let appURL = URL(fileURLWithPath: "/Applications/MuseEditor.app")
        let oldAppURL = URL(fileURLWithPath: "/tmp/MuseEditor.app")
        let previous = directory.appendingPathComponent("muse-editor")
        try CommandLineToolInstaller.scriptContent(appBundleURL: oldAppURL).write(to: previous, atomically: true, encoding: .utf8)
        let searchPath = "\(directory.path):\(competingDirectory.path)"

        try CommandLineToolInstaller.refreshExistingInstallation(appBundleURL: appURL, directory: directory, searchPath: searchPath)
        #expect(CommandLineToolInstaller.installState(appBundleURL: appURL, directory: directory, searchPath: searchPath) == .occupied(competingCommand))
        #expect(throws: CommandLineToolInstaller.InstallError.self) {
            try CommandLineToolInstaller.install(appBundleURL: appURL, directory: directory, searchPath: searchPath)
        }
        #expect(try String(contentsOf: previous, encoding: .utf8) == CommandLineToolInstaller.scriptContent(appBundleURL: appURL))
        #expect(try String(contentsOf: competingCommand, encoding: .utf8) == foreignScript)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("me").path))
    }

    @Test("upgrades a stock qe and preserves a link to its wait command")
    func upgradesLegacyCommandLineInstallation() throws {
        let directory = try makeTempDirectory("legacy-cli")
        defer { try? FileManager.default.removeItem(at: directory) }
        let appURL = URL(fileURLWithPath: "/Applications/MuseEditor.app")
        let legacyURL = directory.appendingPathComponent("qe")
        let waitLinkURL = directory.appendingPathComponent("qe_wait")
        // Stock script from 2.2 with an arbitrary (properly quoted) app path.
        let oldScript = #"""
        #!/bin/zsh
        set -e

        app_path='/Applications/Qeditor.app'
        if [[ ! -d "$app_path" ]]; then
          app_path='/tmp/Owner'\''s Qeditor.app'
        fi

        if [[ $# -eq 0 ]]; then
          exec /usr/bin/open -a "$app_path"
        fi

        for target in "$@"; do
          if [[ "$target" == *"://"* ]]; then
            /usr/bin/open -a "$app_path" "$target"
            continue
          fi

          if [[ "$target" != /* ]]; then
            target="$PWD/$target"
          fi

          # 用 macOS 原生的 document-open 事件传路径：AppDelegate 收得到，
          # 且不依赖当前有没有已经打开的编辑器窗口。
          /usr/bin/open -a "$app_path" "$target"
        done
        """#
        try oldScript.write(to: legacyURL, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: waitLinkURL.path, withDestinationPath: "qe")
        try CommandLineToolInstaller.refreshExistingInstallation(appBundleURL: appURL, directory: directory, searchPath: "")
        #expect(CommandLineToolInstaller.installState(appBundleURL: appURL, directory: directory, searchPath: "") == .installed)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)) == ["me", "qe", "qe_wait"])
        #expect(try String(contentsOf: legacyURL, encoding: .utf8) == CommandLineToolInstaller.scriptContent(appBundleURL: appURL))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: waitLinkURL.path) == "qe")
        #expect(FileManager.default.isExecutableFile(atPath: legacyURL.path))
    }

    @Test("leaves third-party legacy commands and an occupied me intact")
    func preservesThirdPartyCommands() throws {
        let directory = try makeTempDirectory("foreign-cli")
        defer { try? FileManager.default.removeItem(at: directory) }
        let appURL = URL(fileURLWithPath: "/Applications/MuseEditor.app")
        let legacyURLs = ["muse-editor", "qe"].map { directory.appendingPathComponent($0) }
        let primaryURL = directory.appendingPathComponent("me")
        let thirdPartyScript = "#!/bin/zsh\nprint third-party"
        for url in legacyURLs {
            try thirdPartyScript.write(to: url, atomically: true, encoding: .utf8)
        }
        try CommandLineToolInstaller.refreshExistingInstallation(appBundleURL: appURL, directory: directory, searchPath: "")
        #expect(CommandLineToolInstaller.installState(appBundleURL: appURL, directory: directory, searchPath: "") == .notInstalled)
        try FileManager.default.createSymbolicLink(atPath: primaryURL.path, withDestinationPath: "not-installed")
        try CommandLineToolInstaller.refreshExistingInstallation(appBundleURL: appURL, directory: directory, searchPath: "")
        #expect(CommandLineToolInstaller.installState(appBundleURL: appURL, directory: directory, searchPath: "") == .occupied(primaryURL))
        #expect(throws: CommandLineToolInstaller.InstallError.self) {
            try CommandLineToolInstaller.install(appBundleURL: appURL, directory: directory, searchPath: "")
        }
        for url in legacyURLs {
            #expect(try String(contentsOf: url, encoding: .utf8) == thirdPartyScript)
        }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: primaryURL.path) == "not-installed")
    }

    @Test("me routes missing files without creating them and preserves native opening", arguments: [false, true])
    @MainActor
    func scriptRoutesMissingFiles(wait: Bool) throws {
        let directory = try makeTempDirectory("cli-draft-routing")
        defer { try? FileManager.default.removeItem(at: directory) }
        let launcher = directory.appendingPathComponent("me")
        let mockOpen = directory.appendingPathComponent("mock-open")
        let waitDirectory = directory.appendingPathComponent("tickets", isDirectory: true)
        let ticketPath = CommandLineToolInstaller.singleQuotedShellString(waitDirectory.path)
        let mock = #"""
        #!/bin/zsh
        print -r -- "${@[-1]}"
        for ticket in \#(ticketPath)/*.qewait(N); do
          print -r -- "$(<"$ticket")"
          /bin/rm -f -- "$ticket"
        done
        """#
        try mock.write(to: mockOpen, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockOpen.path)
        try CommandLineToolInstaller.scriptContent(
            waitDirectory: waitDirectory,
            openExecutableURL: mockOpen,
            appRunningExecutableURL: URL(fileURLWithPath: "/usr/bin/true")
        ).write(to: launcher, atomically: true, encoding: .utf8)

        func run(_ path: String) throws -> (Int32, String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = [launcher.path] + (wait ? ["-w"] : []) + [path]
            process.currentDirectoryURL = directory
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationStatus, text)
        }

        let filename = "新文档 #+&%.md"
        let file = directory.appendingPathComponent(filename)
        let (status, output) = try run(filename)
        #expect(status == 0)
        let callbackLine = try #require(output.split(separator: "\n").first { $0.hasPrefix("qeditor://") })
        let callback = try #require(URL(string: String(callbackLine)))
        let parsed = try #require(QeditorExternalURLParser.fileURL(fromOpenURL: callback))
        #expect(QeWaitPath.canonicalPath(parsed.path) == QeWaitPath.canonicalPath(file.path))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        if wait {
            #expect(output.contains("path=\(QeWaitPath.canonicalPath(file.path))"))
        }

        try Data("already here".utf8).write(to: file)
        let (existingStatus, existingOutput) = try run(file.path)
        #expect(existingStatus == 0)
        #expect(existingOutput.split(separator: "\n").first == Substring(file.path))
        #expect(try String(contentsOf: file, encoding: .utf8) == "already here")

        let (invalidStatus, invalidOutput) = try run("not-a-folder/new.md")
        #expect(invalidStatus == 1)
        #expect(invalidOutput.contains("the parent folder does not exist"))
        #expect(!invalidOutput.contains("qeditor://"))
        if wait {
            #expect(try FileManager.default.contentsOfDirectory(atPath: waitDirectory.path).isEmpty)
        }
    }

    @Test("me script parses -w/--wait and is valid zsh")
    func scriptSupportsWait() throws {
        let waitDirectory = URL(fileURLWithPath: "/tmp/Qeditor Wait's Dir", isDirectory: true)
        let script = CommandLineToolInstaller.scriptContent(
            appBundleURL: URL(fileURLWithPath: "/Applications/MuseEditor.app"),
            waitDirectory: waitDirectory
        )
        #expect(script.contains("-w|--wait) wait_mode=1"))
        #expect(script.contains("*_wait"))
        #expect(script.contains("ensure_app_launched"))
        #expect(script.contains("qeditor://open?path=$encoded"))
        #expect(script.contains("wait_dir='/tmp/Qeditor Wait'\\''s Dir'"))
        #expect(script.contains("resolved=\"${target:A}\""))
        #expect(script.contains("$'\\n'"))
        #expect(script.contains(".\(QeWaitTicket.fileExtension)\""))

        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("qe-syntax-\(UUID().uuidString)")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-n", scriptURL.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
