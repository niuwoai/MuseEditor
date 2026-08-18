//
//  AppStateGitStatus.swift
//  WillDeep
//
//  Extracted from AppState.swift in v1.52.1-rc42 (stage-3 code-health
//  pass). Houses the pure-static git plumbing AppState uses for sidebar
//  status markers, the status-bar branch name, and the Agent-mode
//  worktree-change summary:
//
//    - GitFileStatusKind / GitRepositoryStatus value types
//    - TimedProcessState helper
//    - The nonisolated static `loadGitStatus`, `loadAgentWorktreeChangeSummary`,
//      and parsing helpers, attached to AppState by extension
//
//  None of this touches instance state — every entry point is
//  `nonisolated static`. The split is purely physical so AppState.swift
//  can drop under the CLAUDE.md §10 size budget.
//

import Foundation

extension AppState {
    nonisolated static func loadGitStatus(
        for directoryURL: URL,
        enumerateUntrackedFiles: Bool = true
    ) -> GitRepositoryStatus {
        guard let repositoryRoot = findGitRepositoryRoot(startingAt: directoryURL) else {
            return GitRepositoryStatus()
        }

        let branch = runGit(arguments: ["branch", "--show-current"], in: repositoryRoot)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let untrackedMode = enumerateUntrackedFiles ? "-uall" : "-unormal"
        let statusOutput = runGit(
            arguments: ["status", "--porcelain=v1", untrackedMode],
            in: repositoryRoot
        )
        let entries = parseGitStatusPorcelain(statusOutput)

        return GitRepositoryStatus(
            repositoryRoot: repositoryRoot,
            branchName: branch.isEmpty ? "detached" : branch,
            entries: entries
        )
    }

    /// 已知的「隐藏缓存 / 构建产物」目录名(小写)。这些目录以 `.` 开头、
    /// 往往没进 `.gitignore`,一旦被 `git status -uall` 递归展开就会灌进
    /// 成百上千个未跟踪文件(如 `.gocache/00/…`),把 diff 预览的文件数 /
    /// 行数直接顶穿阈值、触发降级,淹没用户真正关心的改动。
    ///
    /// 刻意用**白名单**而非「凡以 `.` 开头的目录一律排除」:`.github`、
    /// `.claude`、`.vscode` 这类隐藏目录里放的常是用户真在改的配置,不能
    /// 误伤。仓库根下以 `.` 开头的**单个文件**(`.gitignore`、`.env`)也不
    /// 受影响——这里只按**目录段**匹配。
    nonisolated static let hiddenCacheDirectoryNames: Set<String> = [
        ".gocache", ".cache", ".gradle", ".venv", ".mypy_cache",
        ".pytest_cache", ".ruff_cache", ".tox", ".terraform",
        ".next", ".nuxt", ".svelte-kit", ".parcel-cache", ".turbo",
        ".yarn", ".pnpm-store", ".sass-cache", ".dart_tool",
    ]

    /// 路径的任意一段命中 `hiddenCacheDirectoryNames` 即视为隐藏缓存路径,
    /// diff 预览收集时跳过。按目录段(`/` 切分)匹配,不匹配根下隐藏文件。
    nonisolated static func isHiddenCacheWorktreePath(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        let directoryComponentCount = path.hasSuffix("/")
            ? components.count
            : max(components.count - 1, 0)
        return components.prefix(directoryComponentCount).contains { segment in
            hiddenCacheDirectoryNames.contains(segment.lowercased())
        }
    }

    /// 解码 git 的 C 风格带引号路径。即使加了 `core.quotePath=false`,
    /// git 对含双引号 / 反斜杠 / 制表符 / 换行等特殊字节的路径仍会用
    /// `"..."` 包裹并转义;这里做兜底解码,保证任何路径都还原成可读文本。
    /// 非引号包裹的路径原样返回。
    ///
    /// 转义规则(对应 git unquote):`\\` `\"` `\t` `\n` `\r`,以及 `\NNN`
    /// 三位八进制字节。多字节 UTF-8(如中文)是连续多个 `\NNN`,必须先收成
    /// 字节再整体按 UTF-8 解码,不能逐字节当字符。
    nonisolated static func unquoteGitPath(_ raw: String) -> String {
        guard raw.count >= 2, raw.hasPrefix("\""), raw.hasSuffix("\"") else { return raw }
        let inner = Array(raw.dropFirst().dropLast())
        var bytes: [UInt8] = []
        var i = 0
        while i < inner.count {
            let ch = inner[i]
            if ch == "\\", i + 1 < inner.count {
                let next = inner[i + 1]
                switch next {
                case "n": bytes.append(0x0A); i += 2
                case "t": bytes.append(0x09); i += 2
                case "r": bytes.append(0x0D); i += 2
                case "\"": bytes.append(0x22); i += 2
                case "\\": bytes.append(0x5C); i += 2
                default:
                    // \NNN 三位八进制
                    if i + 3 < inner.count,
                       next.isNumber,
                       let b = UInt8(String(inner[(i + 1)...(i + 3)]), radix: 8) {
                        bytes.append(b)
                        i += 4
                    } else {
                        bytes.append(contentsOf: Array(String(ch).utf8))
                        i += 1
                    }
                }
            } else {
                bytes.append(contentsOf: Array(String(ch).utf8))
                i += 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    nonisolated static func parseGitStatusPorcelain(_ output: String) -> [String: GitFileStatusKind] {
        var result: [String: GitFileStatusKind] = [:]

        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard line.count >= 4 else { continue }
            let x = line[line.startIndex]
            let y = line[line.index(after: line.startIndex)]
            let pathStart = line.index(line.startIndex, offsetBy: 3)
            var path = String(line[pathStart...])
            if let renameRange = path.range(of: " -> ") {
                path = String(path[renameRange.upperBound...])
            }
            path = unquoteGitPath(path)

            result[path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))] = GitFileStatusKind(indexStatus: x, workTreeStatus: y)
        }

        return result
    }

    nonisolated static func findGitRepositoryRoot(startingAt directoryURL: URL) -> URL? {
        var currentURL = directoryURL.standardizedFileURL
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: currentURL.path, isDirectory: &isDirectory),
           !isDirectory.boolValue {
            currentURL.deleteLastPathComponent()
        }

        let topLevel = runGit(arguments: ["rev-parse", "--show-toplevel"], in: currentURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !topLevel.isEmpty {
            return URL(fileURLWithPath: topLevel).standardizedFileURL
        }

        while true {
            if FileManager.default.fileExists(atPath: currentURL.appendingPathComponent(".git").path) {
                return currentURL
            }

            // Foundation can represent the parent of "/" as "/..". Normalize
            // every step so the root comparison converges instead of growing
            // into "/../.." forever and exhausting memory.
            let parentURL = currentURL.deletingLastPathComponent().standardizedFileURL
            guard parentURL.path != currentURL.path else { return nil }
            currentURL = parentURL
        }
    }

    /// Reports whether git can restore the workspace to a committed
    /// baseline. Approval policy no longer depends on this diagnostic: Smart
    /// review trusts the workspace boundary, while Strict mode always asks.
    nonisolated static func hasRecoverableGitBaseline(startingAt directoryURL: URL?) -> Bool {
        guard let directoryURL,
              let repositoryRoot = findGitRepositoryRoot(startingAt: directoryURL) else {
            return false
        }
        return runGitCommand(
            arguments: ["rev-parse", "--verify", "HEAD"],
            in: repositoryRoot
        ).succeeded
    }

    nonisolated static let maxGitOutputBytes = 512 * 1024
    // 5 秒是交互式 UI 刷新可接受的上限;但 XeditTests 1495 用例全并行时
    // fork/exec 与磁盘被打爆,git 进程随机超过 5 秒被 terminate,runGit
    // 静默返回空串,git 类测试的失败集合因此每轮不同。测试进程内统一放宽,
    // 产品运行时行为不变。
    nonisolated static let gitCommandTimeout: TimeInterval = {
        let environment = ProcessInfo.processInfo.environment
        let isRunningTests = environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
            || environment["XCTestBundlePath"] != nil
        return isRunningTests ? 60 : 5
    }()
    nonisolated static let worktreeDiffPreviewMaxFiles = 40
    nonisolated static let worktreeDiffPreviewMaxChangedLines = 1_200
    nonisolated static let worktreeDiffPreviewMaxUTF8Bytes = 96 * 1024
    nonisolated static let worktreeDiffPreviewGeneratedFileThreshold = 8
    nonisolated static let worktreeDiffPreviewFileListLimit = 80
    nonisolated static let worktreeDiffPreviewMaxUntrackedFileBytes = 64 * 1024
    nonisolated static let worktreeDiffPreviewMaxUntrackedTotalBytes = 96 * 1024

    nonisolated static func runGit(
        arguments: [String],
        in repositoryRoot: URL,
        allowedExitStatuses: Set<Int32> = [0],
        timeout: TimeInterval = gitCommandTimeout
    ) -> String {
        let result = runGitCommand(
            arguments: arguments,
            in: repositoryRoot,
            allowedExitStatuses: allowedExitStatuses,
            timeout: timeout
        )
        return result.succeeded ? result.stdout : ""
    }

    nonisolated static func runGitCommand(
        arguments: [String],
        in repositoryRoot: URL,
        allowedExitStatuses: Set<Int32> = [0],
        timeout: TimeInterval = gitCommandTimeout
    ) -> GitCommandResult {
        // 满载(全并行测试、系统 fork 风暴)时 posix_spawn 可能瞬态失败
        // (EAGAIN),process.run() 抛错会被 runGit 吞成空串,表现为"git 没
        // 输出"的随机假象。spawn 失败带退避重试;真正跑起来后的失败(非零
        // 退出、超时)不重试,语义不变。
        var attempt = 0
        while true {
            let result = runGitCommandOnce(
                arguments: arguments,
                in: repositoryRoot,
                allowedExitStatuses: allowedExitStatuses,
                timeout: timeout
            )
            let spawnFailed = result.status == -1 && !result.timedOut
            guard spawnFailed, attempt < 2 else { return result }
            attempt += 1
            Thread.sleep(forTimeInterval: 0.05 * Double(attempt))
        }
    }

    private nonisolated static func runGitCommandOnce(
        arguments: [String],
        in repositoryRoot: URL,
        allowedExitStatuses: Set<Int32>,
        timeout: TimeInterval
    ) -> GitCommandResult {
        let process = Process()
        let outputID = UUID().uuidString
        let temporaryDirectory = FileManager.default.temporaryDirectory
        let stdoutURL = temporaryDirectory
            .appendingPathComponent("willdeep-git-\(outputID).stdout")
        let stderrURL = temporaryDirectory
            .appendingPathComponent("willdeep-git-\(outputID).stderr")
        guard FileManager.default.createFile(atPath: stdoutURL.path, contents: nil),
              FileManager.default.createFile(atPath: stderrURL.path, contents: nil) else {
            try? FileManager.default.removeItem(at: stdoutURL)
            try? FileManager.default.removeItem(at: stderrURL)
            return GitCommandResult(
                status: -1,
                stdout: "",
                stderr: "Unable to create temporary Git output files.",
                timedOut: false
            )
        }
        defer {
            try? FileManager.default.removeItem(at: stdoutURL)
            try? FileManager.default.removeItem(at: stderrURL)
        }
        let stdoutHandle: FileHandle
        let stderrHandle: FileHandle
        do {
            stdoutHandle = try FileHandle(forWritingTo: stdoutURL)
            stderrHandle = try FileHandle(forWritingTo: stderrURL)
        } catch {
            return GitCommandResult(
                status: -1,
                stdout: "",
                stderr: error.localizedDescription,
                timedOut: false
            )
        }
        let runState = TimedProcessState()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        // `core.quotePath=false`:git 默认把路径里的非 ASCII 字节用八进制
        // 转义(并加双引号)输出,中文文件名于是显示成 "\351\207\215…"
        // (用户反馈:composer 上方已更改文件列表全是反斜杠数字)。关掉它
        // 让 git 直接吐 UTF-8 路径。`-c key=value` 是全局选项,必须排在子
        // 命令前面,所以前插到 arguments。对所有 git 调用统一生效(status /
        // diff numstat / branch / worktree list / rev-parse …)。
        process.arguments = ["-c", "core.quotePath=false"] + arguments
        process.currentDirectoryURL = repositoryRoot
        process.environment = ProcessInfo.processInfo.environment.merging([
            "GIT_OPTIONAL_LOCKS": "0",
            "GIT_TERMINAL_PROMPT": "0"
        ]) { current, _ in current }
        process.standardOutput = stdoutHandle
        process.standardError = stderrHandle

        do {
            try process.run()
        } catch {
            stdoutHandle.closeFile()
            stderrHandle.closeFile()
            return GitCommandResult(status: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        // `Process` has duplicated these descriptors into the child. Closing
        // the parent copies prevents descriptor accumulation while regular
        // files avoid pipe backpressure and DispatchGroup/EOF deadlocks.
        stdoutHandle.closeFile()
        stderrHandle.closeFile()

        let timeoutWorkItem = DispatchWorkItem {
            runState.markTimedOut()
            if process.isRunning {
                process.terminate()
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
                if process.isRunning {
                    process.interrupt()
                }
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWorkItem)

        process.waitUntilExit()
        timeoutWorkItem.cancel()
        let stdoutData = readLimitedProcessOutput(
            at: stdoutURL,
            limit: maxGitOutputBytes
        )
        let stderrData = readLimitedProcessOutput(
            at: stderrURL,
            limit: maxGitOutputBytes
        )

        return GitCommandResult(
            status: process.terminationStatus,
            stdout: decodeProcessOutput(stdoutData),
            stderr: decodeProcessOutput(stderrData),
            timedOut: runState.didTimeout,
            allowedExitStatuses: allowedExitStatuses
        )
    }

    private nonisolated static func readLimitedProcessOutput(
        at url: URL,
        limit: Int
    ) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return Data()
        }
        defer { handle.closeFile() }
        return (try? handle.read(upToCount: limit)) ?? Data()
    }

    private nonisolated static func decodeProcessOutput(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? decodeText(from: data)
    }
}

nonisolated struct GitCommandResult: Equatable, Sendable {
    var status: Int32
    var stdout: String
    var stderr: String
    var timedOut: Bool
    var allowedExitStatuses: Set<Int32>

    nonisolated init(
        status: Int32,
        stdout: String,
        stderr: String,
        timedOut: Bool,
        allowedExitStatuses: Set<Int32> = [0]
    ) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.allowedExitStatuses = allowedExitStatuses
    }

    nonisolated var succeeded: Bool {
        !timedOut && allowedExitStatuses.contains(status)
    }

    nonisolated var userMessage: String {
        if timedOut { return "git command timed out" }
        let details = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !details.isEmpty { return details }
        let output = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !output.isEmpty { return output }
        return "git exited with status \(status)"
    }
}

nonisolated final class TimedProcessState: @unchecked Sendable {
    private let lock = NSLock()
    private var timedOut = false

    func markTimedOut() {
        lock.lock()
        timedOut = true
        lock.unlock()
    }

    var didTimeout: Bool {
        lock.lock()
        let value = timedOut
        lock.unlock()
        return value
    }
}

enum GitFileStatusKind: String, Equatable {
    case modified = "M"
    case added = "A"
    case deleted = "D"
    case renamed = "R"
    case untracked = "?"

    nonisolated init(indexStatus: Character, workTreeStatus: Character) {
        if indexStatus == "?" || workTreeStatus == "?" {
            self = .untracked
        } else if indexStatus == "A" || workTreeStatus == "A" {
            self = .added
        } else if indexStatus == "D" || workTreeStatus == "D" {
            self = .deleted
        } else if indexStatus == "R" || workTreeStatus == "R" {
            self = .renamed
        } else {
            self = .modified
        }
    }

    nonisolated static func aggregate(_ kinds: [GitFileStatusKind]) -> GitFileStatusKind? {
        kinds.max { $0.folderPriority < $1.folderPriority }
    }

    private nonisolated var folderPriority: Int {
        switch self {
        case .deleted:
            return 50
        case .renamed:
            return 40
        case .modified:
            return 30
        case .added:
            return 20
        case .untracked:
            return 10
        }
    }
}

struct GitRepositoryStatus: Equatable {
    var repositoryRoot: URL?
    var branchName: String?
    var entries: [String: GitFileStatusKind]

    nonisolated init(repositoryRoot: URL? = nil, branchName: String? = nil, entries: [String: GitFileStatusKind] = [:]) {
        self.repositoryRoot = repositoryRoot
        self.branchName = branchName
        self.entries = entries
    }

    nonisolated var isRepository: Bool {
        repositoryRoot != nil
    }

    nonisolated func kind(for url: URL) -> GitFileStatusKind? {
        guard let repositoryRoot else { return nil }
        let rootPath = repositoryRoot.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path == rootPath || path.hasPrefix(rootPath + "/") else { return nil }
        let relativePath = String(path.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let kind = entries[relativePath] {
            return kind
        }

        let prefix = relativePath.isEmpty ? "" : relativePath + "/"
        let childKinds = entries.compactMap { path, kind in
            path.hasPrefix(prefix) ? kind : nil
        }
        return GitFileStatusKind.aggregate(childKinds)
    }
}

extension AppState {
    func refreshGitStatus() {
        gitStatusRefreshTask?.cancel()

        guard let rootDirectory else {
            let emptyStatus = GitRepositoryStatus()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.gitStatus != emptyStatus {
                    self.gitStatus = emptyStatus
                }
            }
            return
        }

        let targetDirectory = rootDirectory.standardizedFileURL
        gitStatusRefreshTask = Task { [weak self] in
            let status = await Task.detached(priority: .utility) {
                // Workspace selection only needs a fast first snapshot. Using
                // -uall here can recursively enumerate enormous untracked
                // build/vendor directories and has caused multi-GB git peaks.
                Self.loadGitStatus(
                    for: targetDirectory,
                    enumerateUntrackedFiles: false
                )
            }.value

            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self,
                      self.rootDirectory?.standardizedFileURL.path == targetDirectory.path else {
                    return
                }
                if self.gitStatus != status {
                    self.gitStatus = status
                }
            }
        }
    }
}
