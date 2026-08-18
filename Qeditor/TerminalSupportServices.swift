//
//  TerminalSupportServices.swift
//  Qeditor
//
//  编辑器内置终端所需的进程树管理、shell 转义与凭据存储。原先分散在
//  Agent 工具层（AgentTools / AgentSettingsStore），Agent 模式移除后
//  就地收敛到终端自己的支撑文件里。
//

import AppKit
import Foundation
import Security

enum TerminalShellQuoting {
    nonisolated static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// 敏感值脱敏：把捷径里绑定的密码等从可见回显中抹掉。
enum TerminalSecretRedactor {
    nonisolated static func redact(_ text: String, secretValues: [String]) -> String {
        var redacted = text
        for secret in secretValues where !secret.isEmpty {
            redacted = redacted.replacingOccurrences(of: secret, with: "••••••")
        }
        return redacted
    }
}

enum TerminalProcessSupport {
    static func waitUntilExit(_ process: Process) async {
        let waiter = Waiter()
        process.terminationHandler = { _ in waiter.resume() }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiter.setContinuation(continuation)
            if !process.isRunning {
                waiter.resume()
            }
        }
        process.terminationHandler = nil
    }

    /// Terminate the shell and every descendant it launched. Killing only the
    /// Foundation `Process` frequently leaves `sh -c` children alive (and the
    /// inherited stdout pipe open), so a stopped command can otherwise keep
    /// consuming resources until its original timeout.
    nonisolated static func terminateProcessTree(
        _ process: Process,
        gracePeriod: TimeInterval = 2
    ) {
        terminateProcessTree(rootPID: process.processIdentifier, gracePeriod: gracePeriod)
    }

    /// PID-based variant for PTY-backed processes such as SwiftTerm's
    /// `LocalProcess`, which does not expose a Foundation `Process`.
    ///
    /// Capture descendants before sending TERM: the root shell/ssh process
    /// can exit immediately, after which libproc can no longer discover
    /// children that ignored the first signal. The delayed identity check
    /// protects the SIGKILL fallback from PID reuse.
    nonisolated static func terminateProcessTree(
        rootPID: pid_t,
        gracePeriod: TimeInterval = 2
    ) {
        guard rootPID > 0 else { return }
        let trackedPIDs = descendantPIDs(of: rootPID) + [rootPID]
        let trackedIdentities = trackedPIDs.compactMap(ProcessIdentity.init(pid:))
        for pid in trackedPIDs {
            _ = Darwin.kill(pid, SIGTERM)
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + gracePeriod) {
            for identity in trackedIdentities where identity.stillMatchesCurrentProcess {
                _ = Darwin.kill(identity.pid, SIGKILL)
            }
        }
    }

    /// Protect the delayed SIGKILL from PID reuse: a short-lived child may
    /// exit after TERM and macOS may recycle its pid before the grace period.
    nonisolated struct ProcessIdentity: Sendable {
        let pid: pid_t
        let startSeconds: UInt64
        let startMicroseconds: UInt64

        init?(pid: pid_t) {
            guard let info = Self.info(for: pid) else { return nil }
            self.pid = pid
            startSeconds = info.pbi_start_tvsec
            startMicroseconds = info.pbi_start_tvusec
        }

        var stillMatchesCurrentProcess: Bool {
            guard let info = Self.info(for: pid) else { return false }
            return info.pbi_start_tvsec == startSeconds
                && info.pbi_start_tvusec == startMicroseconds
        }

        private static func info(for pid: pid_t) -> proc_bsdinfo? {
            var info = proc_bsdinfo()
            let byteCount = withUnsafeMutablePointer(to: &info) { pointer in
                proc_pidinfo(
                    pid,
                    PROC_PIDTBSDINFO,
                    0,
                    pointer,
                    Int32(MemoryLayout<proc_bsdinfo>.size)
                )
            }
            guard byteCount == MemoryLayout<proc_bsdinfo>.size else { return nil }
            return info
        }
    }

    /// libproc reports PID counts (not byte counts); recurse before appending
    /// each child so signals travel deepest-first.
    nonisolated static func descendantProcessIdentities(of rootPID: pid_t) -> [ProcessIdentity] {
        descendantPIDs(of: rootPID).compactMap(ProcessIdentity.init(pid:))
    }

    nonisolated static func terminateProcessIdentities(
        _ identities: [ProcessIdentity],
        gracePeriod: TimeInterval = 2
    ) {
        let live = identities.filter(\.stillMatchesCurrentProcess)
        for identity in live {
            _ = Darwin.kill(identity.pid, SIGTERM)
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + gracePeriod) {
            for identity in live where identity.stillMatchesCurrentProcess {
                _ = Darwin.kill(identity.pid, SIGKILL)
            }
        }
    }

    private nonisolated static func descendantPIDs(of rootPID: pid_t) -> [pid_t] {
        var visited: Set<pid_t> = [rootPID]
        var result: [pid_t] = []

        func collect(parentPID: pid_t) {
            let capacity = proc_listchildpids(parentPID, nil, 0)
            guard capacity > 0 else { return }
            var children = [pid_t](repeating: 0, count: Int(capacity))
            let count = children.withUnsafeMutableBytes { buffer in
                proc_listchildpids(parentPID, buffer.baseAddress, Int32(buffer.count))
            }
            guard count > 0 else { return }
            for childPID in children.prefix(Int(count)) where childPID > 0 {
                guard visited.insert(childPID).inserted else { continue }
                collect(parentPID: childPID)
                result.append(childPID)
            }
        }

        collect(parentPID: rootPID)
        return result
    }

    private nonisolated final class Waiter: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Never>?
        private var didResume = false

        func setContinuation(_ continuation: CheckedContinuation<Void, Never>) {
            lock.lock()
            if didResume {
                lock.unlock()
                continuation.resume()
                return
            }
            self.continuation = continuation
            lock.unlock()
        }

        func resume() {
            lock.lock()
            guard !didResume else {
                lock.unlock()
                return
            }
            didResume = true
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume()
        }
    }
}
enum EditorCredentialStore {
    nonisolated static let referencePrefix = "keychain://"
    nonisolated private static let releaseKeychainService = "com.willdeep.credentials"
    nonisolated private static let debugKeychainService = "com.willdeep.credentials.debug"
    /// Unsandboxed macOS apps otherwise fall back to the legacy file-based
    /// Keychain, whose per-binary ACL can repeatedly show the password-only
    /// "wants to use your confidential information" dialog after an update.
    /// The Data Protection Keychain uses the signed app access group instead
    /// and follows the Mac's normal login / Touch ID unlock state.
    nonisolated static let usesDataProtectionKeychain = WillDeepKeychainStore.usesDataProtectionKeychain
    nonisolated static let appCredentialAccessGroup = WillDeepKeychainStore.accessGroup

    nonisolated(unsafe) private static var testKeychainServiceOverride: String?
    nonisolated(unsafe) private static var testKeychainStorage: [String: String]?
    nonisolated(unsafe) private static var xctestKeychainStorage: [String: String] = [:]
    nonisolated(unsafe) private static var testLoadCounts: [String: Int] = [:]
    nonisolated(unsafe) private static var testSaveCounts: [String: Int] = [:]

    nonisolated private static var keychainService: String {
        if let testKeychainServiceOverride {
            return testKeychainServiceOverride
        }
        #if DEBUG
        return serviceName(debugBuild: true)
        #else
        return serviceName(debugBuild: false)
        #endif
    }

    nonisolated static func serviceName(debugBuild: Bool) -> String {
        debugBuild ? debugKeychainService : releaseKeychainService
    }

    nonisolated private static var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    @discardableResult
    static func _setTestKeychainServiceOverride(_ service: String?) -> String {
        testKeychainServiceOverride = service
        testKeychainStorage = service == nil ? nil : [:]
        return keychainService
    }

    static func _wipeTestKeychain() {
        if testKeychainStorage != nil {
            testKeychainStorage?.removeAll()
            _resetTestAccessCounts()
            return
        }

        if isRunningUnderXCTest {
            xctestKeychainStorage.removeAll()
            _resetTestAccessCounts()
            return
        }

        guard let service = testKeychainServiceOverride else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func _resetTestAccessCounts() {
        testLoadCounts.removeAll()
        testSaveCounts.removeAll()
    }

    static func _testLoadCount(account: String) -> Int {
        testLoadCounts[account] ?? 0
    }

    static func _testSaveCount(account: String) -> Int {
        testSaveCounts[account] ?? 0
    }

    nonisolated static func reference(account: String) -> String {
        "\(referencePrefix)\(account)"
    }

    nonisolated static func mcpAccount(serverID: String, kind: String, key: String) -> String {
        "mcp/\(sanitize(serverID))/\(sanitize(kind))/\(sanitize(key))"
    }

    nonisolated static func skillAccount(entryID: String, credentialID: String) -> String {
        "skill/\(sanitize(entryID))/\(sanitize(credentialID))"
    }

    nonisolated static func save(_ secret: String, account: String) {
        _ = saveReportingStatus(secret, account: account)
    }

    /// Same as `save`, but surfaces the raw Keychain `OSStatus` so callers can
    /// log *why* a write failed instead of only inferring it from a later
    /// readback miss. Returns `errSecSuccess` for the in-memory test/XCTest
    /// stores (they cannot fail).
    @discardableResult
    nonisolated static func saveReportingStatus(_ secret: String, account: String) -> OSStatus {
        testSaveCounts[account, default: 0] += 1
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            delete(account: account)
            return errSecSuccess
        }

        if testKeychainStorage != nil {
            testKeychainStorage?[account] = trimmed
            return errSecSuccess
        }

        if isRunningUnderXCTest {
            xctestKeychainStorage[account] = trimmed
            return errSecSuccess
        }

        return WillDeepKeychainStore.save(
            trimmed,
            service: keychainService,
            account: account
        )
    }

    nonisolated static func load(account: String) -> String {
        testLoadCounts[account, default: 0] += 1
        if let testKeychainStorage {
            return testKeychainStorage[account] ?? ""
        }

        if isRunningUnderXCTest {
            return xctestKeychainStorage[account] ?? ""
        }

        return WillDeepKeychainStore.load(
            service: keychainService,
            account: account
        ) ?? ""
    }

    /// Returns account names only; secret bytes never leave Keychain. This is
    /// used to discover protected Composer secrets created before the alias
    /// index existed, so upgrades do not make those entries invisible.
    nonisolated static func accounts(matchingPrefix prefix: String) -> [String] {
        if let testKeychainStorage {
            return testKeychainStorage.keys.filter { $0.hasPrefix(prefix) }.sorted()
        }

        if isRunningUnderXCTest {
            return xctestKeychainStorage.keys.filter { $0.hasPrefix(prefix) }.sorted()
        }

        return WillDeepKeychainStore.accounts(
            service: keychainService,
            matchingPrefix: prefix
        )
    }

    nonisolated static func delete(account: String) {
        if testKeychainStorage != nil {
            testKeychainStorage?.removeValue(forKey: account)
            return
        }

        if isRunningUnderXCTest {
            xctestKeychainStorage.removeValue(forKey: account)
            return
        }

        WillDeepKeychainStore.delete(service: keychainService, account: account)
    }

    nonisolated static func isReference(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(referencePrefix)
            || value.contains("${credential:")
    }

    nonisolated static func resolve(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix(referencePrefix) {
            return load(account: String(trimmed.dropFirst(referencePrefix.count)))
        }

        var resolved = value
        while let range = resolved.range(of: "${credential:") {
            guard let end = resolved[range.upperBound...].firstIndex(of: "}") else { break }
            let account = String(resolved[range.upperBound..<end])
            let secret = load(account: account)
            resolved.replaceSubrange(range.lowerBound...end, with: secret)
        }
        return resolved
    }

    nonisolated static func hasSecret(reference value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix(referencePrefix) {
            return !load(account: String(trimmed.dropFirst(referencePrefix.count))).isEmpty
        }
        return false
    }

    nonisolated private static func sanitize(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.:"))
        let scalars = value.unicodeScalars.map { scalar -> Character in
            allowed.contains(scalar) ? Character(scalar) : "-"
        }
        return String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

}
