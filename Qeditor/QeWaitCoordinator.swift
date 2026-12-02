//
//  QeWaitCoordinator.swift
//  Qeditor
//
//  `qe -w` / `qe --wait` 的编辑器侧：让 git、crontab、WillDeep CLI 这类把
//  $EDITOR 当阻塞编辑器用的工具能等到用户关掉对应标签/窗口。
//
//  机制：票据文件（ticket）。
//
//  - `qe -w file` 在 `~/Library/Application Support/Qeditor/qe-wait/` 下原子
//    写入 `<token>.qewait`，内容是 `path=<realpath>` 与 `client=<qe 的 PID>`，
//    然后照常 `open -a MuseEditor.app file`，再轮询这个文件。
//  - Qeditor 用 kqueue 监视该目录，并跟踪每个编辑器窗口的已打开路径。看到新票据
//    时写回 `editor=<自身 PID>`（确认收到），路径出现在某个标签/窗口根目录里时
//    再写 `opened=1`（上膛）；上膛后路径不再打开任何地方，就删除票据（放行）。
//  - qe 看到票据消失即以 0 退出；看到 `editor` 进程不在了（崩溃）以 1 退出；
//    长时间无人确认（Qeditor 没起来或版本太旧）也以 1 退出；Ctrl+C 删票据后
//    以 130 退出。Qeditor 正常退出时删除自己负责的全部票据。
//
//  为什么不用 DistributedNotificationCenter：zsh 脚本收不到分布式通知，得另外
//  捆一个常驻 helper；而且通知是「错过即丢」的，qe 启动早于 Qeditor 或者
//  Qeditor 崩溃重启都会丢信号。票据文件天然持久、可轮询，一张票据对应一个
//  等待方，同一文件被多个 qe 等待也互不干扰。
//

import Foundation
import Combine
import Darwin

// MARK: - Path canonicalization

nonisolated enum QeWaitPath {
    /// 把路径规范化到「同一个磁盘对象只有一种写法」：
    ///
    /// - 解析符号链接，`/tmp` → `/private/tmp`、`/var` → `/private/var`。
    ///   注意不能用 `URL.resolvingSymlinksInPath()` 或
    ///   `NSString.standardizingPath`：Foundation 会刻意把 `/private` 前缀
    ///   剥掉，和 qe 里 zsh `${path:A}`（realpath(3)）的结果对不上。
    /// - realpath(3) 在 APFS 上同时把大小写修正为磁盘上的写法。
    /// - 文件还不存在时（`me -w new.md` 打开草稿），只解析最长的已存在前缀，
    ///   其余路径组件原样拼回。
    nonisolated static func canonicalPath(_ rawPath: String) -> String {
        let standardized = URL(fileURLWithPath: rawPath).standardizedFileURL
        var current = standardized
        var missingComponents: [String] = []

        while true {
            if let resolved = realpathString(current.path) {
                return missingComponents.reversed().reduce(resolved) { partial, component in
                    (partial as NSString).appendingPathComponent(component)
                }
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                return standardized.path
            }
            missingComponents.append(current.lastPathComponent)
            current = parent
        }
    }

    nonisolated private static func realpathString(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

// MARK: - Ticket

nonisolated struct QeWaitTicket: Equatable {
    static let fileExtension = "qewait"

    private enum Key {
        static let path = "path"
        static let client = "client"
        static let editor = "editor"
        static let opened = "opened"
    }

    private static let openedFlag = "1"

    var path: String
    var clientPID: pid_t?
    var editorPID: pid_t?
    var isOpened: Bool

    nonisolated init(path: String, clientPID: pid_t?, editorPID: pid_t? = nil, isOpened: Bool = false) {
        self.path = path
        self.clientPID = clientPID
        self.editorPID = editorPID
        self.isOpened = isOpened
    }

    /// 票据格式：每行 `key=value`，按第一个 `=` 切分（路径里可以有 `=`）。
    /// 未知键忽略，便于以后扩展；没有 `path` 的内容视为无效票据。
    nonisolated static func parse(_ contents: String) -> QeWaitTicket? {
        var fields: [String: String] = [:]
        for line in contents.split(whereSeparator: \.isNewline) {
            guard let separator = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<separator])
            let value = String(line[line.index(after: separator)...])
            fields[key] = value
        }
        guard let path = fields[Key.path], !path.isEmpty else { return nil }
        return QeWaitTicket(
            path: path,
            clientPID: fields[Key.client].flatMap { pid_t($0) },
            editorPID: fields[Key.editor].flatMap { pid_t($0) },
            isOpened: fields[Key.opened] == openedFlag
        )
    }

    nonisolated func serialized() -> String {
        var lines = ["\(Key.path)=\(path)"]
        if let clientPID { lines.append("\(Key.client)=\(clientPID)") }
        if let editorPID { lines.append("\(Key.editor)=\(editorPID)") }
        if isOpened { lines.append("\(Key.opened)=\(Self.openedFlag)") }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Reconcile decision (pure, unit-tested)

nonisolated enum QeWaitAction: Equatable {
    /// 什么都不做（等待打开、仍在打开，或归另一个存活的 Qeditor 进程管）。
    case keep
    /// 改写票据（确认收到 / 上膛 / 接管已死编辑器进程的票据）。
    case update(QeWaitTicket)
    /// 删除票据，让 qe 返回。
    case release
}

nonisolated enum QeWaitMatcher {
    /// 单张票据在当前状态下该怎么处理。
    ///
    /// - Parameters:
    ///   - openPaths: 当前所有编辑器窗口里打开的规范化路径（标签 + 窗口根目录）。
    ///   - currentPID: 本 Qeditor 进程。
    ///   - isProcessAlive: 进程存活探测，测试里注入。
    nonisolated static func action(
        for ticket: QeWaitTicket,
        openPaths: Set<String>,
        currentPID: pid_t,
        isProcessAlive: (pid_t) -> Bool
    ) -> QeWaitAction {
        // 等待方已经不在（qe 被 SIGKILL、终端被关）：票据是垃圾，直接清掉。
        if let clientPID = ticket.clientPID, !isProcessAlive(clientPID) {
            return .release
        }

        // 另一个仍存活的 Qeditor 进程（比如同时开着的开发构建）已经认领。
        if let editorPID = ticket.editorPID,
           editorPID != currentPID,
           isProcessAlive(editorPID) {
            return .keep
        }

        let isOpenNow = openPaths.contains(QeWaitPath.canonicalPath(ticket.path))
        let ownedByMe = ticket.editorPID == currentPID

        if ownedByMe, ticket.isOpened, !isOpenNow {
            return .release
        }

        // 未认领、或原编辑器进程已死（崩溃后重启）：由本进程认领。
        var updated = ticket
        updated.editorPID = currentPID
        updated.isOpened = ticket.isOpened && ownedByMe || isOpenNow
        return updated == ticket ? .keep : .update(updated)
    }

    /// Qeditor 正常退出时：放行本进程认领的票据，以及尚未被任何进程认领的
    /// 票据（qe 发出了打开请求但 Qeditor 在处理前就退出了）。
    nonisolated static func shouldReleaseOnTermination(
        _ ticket: QeWaitTicket,
        currentPID: pid_t,
        isProcessAlive: (pid_t) -> Bool
    ) -> Bool {
        guard let editorPID = ticket.editorPID else { return true }
        return editorPID == currentPID || !isProcessAlive(editorPID)
    }

    /// 编辑器窗口里「打开着」的路径：非 Untitled 标签的文件 + 窗口根目录。
    nonisolated static func openPaths(tabURLs: [URL], rootDirectory: URL?) -> Set<String> {
        var paths = Set(tabURLs.map { QeWaitPath.canonicalPath($0.path) })
        if let rootDirectory {
            paths.insert(QeWaitPath.canonicalPath(rootDirectory.path))
        }
        return paths
    }

    nonisolated static func isProcessAlive(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        // EPERM：进程存在但属于别的用户，仍算存活。
        return errno == EPERM
    }
}

// MARK: - Coordinator

@MainActor
final class QeWaitCoordinator {
    static let shared = QeWaitCoordinator()

    nonisolated static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("Qeditor", isDirectory: true)
            .appendingPathComponent("qe-wait", isDirectory: true)
    }

    let directory: URL
    private let currentPID: pid_t
    private var isRunning = false
    private var directorySource: DispatchSourceFileSystemObject?
    private var openPathsByEditor: [ObjectIdentifier: Set<String>] = [:]
    private var subscriptions: [ObjectIdentifier: AnyCancellable] = [:]

    init(directory: URL = QeWaitCoordinator.defaultDirectory, currentPID: pid_t = getpid()) {
        self.directory = directory
        self.currentPID = currentPID
    }

    /// App 启动完成后调用一次；XCTest 宿主不调用，避免测试进程认领真实票据。
    func start() {
        guard !isRunning else { return }
        isRunning = true
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            NSLog("Qeditor qe-wait: cannot create %@: %@", directory.path, error.localizedDescription)
        }
        startWatchingDirectory()
        reconcile()
    }

    /// 编辑器窗口出现时登记：跟踪它的标签与根目录变化。
    func track(_ appState: AppState) {
        let key = ObjectIdentifier(appState)
        // `@Published` 在 willSet 时发出新值，这里直接用发出的值计算，
        // 不回读 appState（那时还是旧值）。`removeDuplicates` 让每次按键
        // 引起的 tabs 变更不触发目录扫描，只有路径集合真正变化才会。
        subscriptions[key] = appState.$tabs
            .map { tabs in tabs.filter { !$0.isUntitled }.map(\.url) }
            .combineLatest(appState.$rootDirectory)
            .map { tabURLs, rootDirectory in
                QeWaitMatcher.openPaths(tabURLs: tabURLs, rootDirectory: rootDirectory)
            }
            .removeDuplicates()
            .sink { [weak self] paths in
                self?.updateOpenPaths(paths, for: key)
            }
    }

    /// 编辑器窗口消失（关闭窗口）时注销：它打开的路径随之视为已关闭。
    func untrack(_ appState: AppState) {
        let key = ObjectIdentifier(appState)
        subscriptions.removeValue(forKey: key)
        openPathsByEditor.removeValue(forKey: key)
        reconcile()
    }

    /// `applicationWillTerminate` 调用：放行所有等待方。
    func releaseAllForTermination() {
        guard isRunning else { return }
        for (url, ticket) in readTickets()
        where QeWaitMatcher.shouldReleaseOnTermination(
            ticket,
            currentPID: currentPID,
            isProcessAlive: QeWaitMatcher.isProcessAlive
        ) {
            removeTicket(at: url)
        }
    }

    private func updateOpenPaths(_ paths: Set<String>, for key: ObjectIdentifier) {
        openPathsByEditor[key] = paths
        reconcile()
    }

    func reconcile() {
        guard isRunning else { return }
        let tickets = readTickets()
        guard !tickets.isEmpty else { return }

        let openPaths = openPathsByEditor.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        for (url, ticket) in tickets {
            switch QeWaitMatcher.action(
                for: ticket,
                openPaths: openPaths,
                currentPID: currentPID,
                isProcessAlive: QeWaitMatcher.isProcessAlive
            ) {
            case .keep:
                continue
            case .update(let updated):
                writeTicket(updated, to: url)
            case .release:
                removeTicket(at: url)
            }
        }
    }

    private func readTickets() -> [(URL, QeWaitTicket)] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return urls
            .filter { $0.pathExtension == QeWaitTicket.fileExtension }
            .compactMap { url in
                // qe 可能正好在这时删除票据（Ctrl+C），读不到就跳过。
                guard let contents = try? String(contentsOf: url, encoding: .utf8),
                      let ticket = QeWaitTicket.parse(contents) else {
                    return nil
                }
                return (url, ticket)
            }
    }

    private func writeTicket(_ ticket: QeWaitTicket, to url: URL) {
        // 原子替换：qe 并发读取时只会看到完整的旧内容或新内容。
        do {
            try Data(ticket.serialized().utf8).write(to: url, options: [.atomic])
        } catch {
            NSLog("Qeditor qe-wait: cannot update %@: %@", url.lastPathComponent, error.localizedDescription)
        }
    }

    private func removeTicket(at url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            // qe 已自行清理。
        } catch {
            NSLog("Qeditor qe-wait: cannot release %@: %@", url.lastPathComponent, error.localizedDescription)
        }
    }

    private func startWatchingDirectory() {
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else {
            NSLog("Qeditor qe-wait: cannot watch %@ (errno %d)", directory.path, errno)
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.reconcile()
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        directorySource = source
        source.resume()
    }
}
