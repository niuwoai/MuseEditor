//
//  CommandLineToolInstaller.swift
//  Qeditor
//
//  Installs `me` and maintains existing MuseEditor-owned CLI entry points.
//

import CryptoKit
import Foundation

nonisolated enum CommandLineToolInstallState: Equatable {
    case installed
    case needsUpdate
    case notInstalled
    case occupied(URL)
}

enum CommandLineToolInstaller {
    enum InstallError: LocalizedError {
        case missingAppBundle
        case occupied(URL)

        var errorDescription: String? {
            switch self {
            case .missingAppBundle:
                return String(localized: "settings.tools.cli-missing-app", defaultValue: "Could not locate the MuseEditor app bundle.")
            case .occupied(let url):
                return L10n.Settings.Tools.occupiedAt(url.path)
            }
        }
    }

    nonisolated static let toolName = "me"
    nonisolated private static let legacyToolName = "qe"
    nonisolated private static let compatibilityToolNames = ["muse-editor", legacyToolName]
    nonisolated private static let installationLock = NSLock()
    nonisolated private static let maximumScriptBytes = 64 * 1024
    nonisolated private static let ownershipMarker = "# Installed by MuseEditor (im.some.qeditor)"
    nonisolated private static let legacyScriptDigests: Set<String> = [
        "0b5d403914be6ca76393953afca531b40aa6776bd266104d6b248705830c5273", // 2.2, open only
        "84af1a0beacfea18b94bd25a81a4591def134c8575d57e964dbd37374552b2c7" // 2.4, with wait
    ]

    nonisolated private static var installDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin", isDirectory: true)
    }

    nonisolated static var installURL: URL {
        installDirectory.appendingPathComponent(toolName)
    }

    nonisolated static func install(
        appBundleURL: URL = Bundle.main.bundleURL,
        directory: URL = installDirectory,
        searchPath: String? = nil
    ) throws {
        try installationLock.withLock {
            try validateAppBundle(appBundleURL)
            let script = scriptContent(appBundleURL: appBundleURL)
            let primaryURL = directory.appendingPathComponent(toolName)
            let primaryState = state(at: primaryURL, script: script)
            switch primaryState {
            case .occupied(let url):
                throw InstallError.occupied(url)
            case .notInstalled:
                if let conflict = conflictingCommand(in: searchPath ?? loginSearchPath) {
                    throw InstallError.occupied(conflict)
                }
                try writeScript(script, to: primaryURL, replacingOwnedScript: false)
            case .needsUpdate:
                try writeScript(script, to: primaryURL, replacingOwnedScript: true)
            case .installed:
                break
            }
            for (url, state) in compatibilityStates(in: directory, script: script) where state == .needsUpdate {
                try writeScript(script, to: url, replacingOwnedScript: true)
            }
        }
    }

    /// Migrate existing opt-ins to `me`. Never add a CLI on a clean launch
    /// or displace an existing command, and only maintain app-owned older names.
    nonisolated static func refreshExistingInstallation(
        appBundleURL: URL = Bundle.main.bundleURL,
        directory: URL = installDirectory,
        searchPath: String? = nil
    ) throws {
        try installationLock.withLock {
            let script = scriptContent(appBundleURL: appBundleURL)
            let primaryURL = directory.appendingPathComponent(toolName)
            let primaryState = state(at: primaryURL, script: script)
            let compatibility = compatibilityStates(in: directory, script: script)
            let legacyUpdates = compatibility.filter { $0.state == .needsUpdate }
            let canMigrate = primaryState == .notInstalled && compatibility.contains {
                $0.state == .installed || $0.state == .needsUpdate
            }
            guard primaryState == .needsUpdate || canMigrate || !legacyUpdates.isEmpty else { return }
            try validateAppBundle(appBundleURL)
            for (url, _) in legacyUpdates {
                try writeScript(script, to: url, replacingOwnedScript: true)
            }
            if primaryState == .needsUpdate {
                try writeScript(script, to: primaryURL, replacingOwnedScript: true)
            } else if canMigrate, conflictingCommand(in: searchPath ?? loginSearchPath) == nil {
                try writeScript(script, to: primaryURL, replacingOwnedScript: false)
            }
        }
    }

    nonisolated private static func compatibilityStates(in directory: URL, script: String) -> [(url: URL, state: CommandLineToolInstallState)] {
        compatibilityToolNames.map { name in
            let url = directory.appendingPathComponent(name)
            return (url, state(at: url, script: script))
        }
    }

    nonisolated private static var loginSearchPath: String {
        LanguageServerExecutableResolver.childProcessEnvironment()["PATH"] ?? LanguageServerExecutableResolver.fallbackPath
    }

    nonisolated private static var processSearchPath: String {
        [ProcessInfo.processInfo.environment["PATH"], LanguageServerExecutableResolver.fallbackPath]
            .compactMap { $0 }
            .joined(separator: ":")
    }

    nonisolated private static func conflictingCommand(in searchPath: String) -> URL? {
        for directory in searchPath.split(separator: ":") where directory.hasPrefix("/") {
            let candidate = URL(fileURLWithPath: String(directory), isDirectory: true).appendingPathComponent(toolName)
            var isDirectory: ObjCBool = false
            let files = FileManager.default
            if files.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
               !isDirectory.boolValue, files.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    nonisolated private static func validateAppBundle(_ appBundleURL: URL) throws {
        guard appBundleURL.pathExtension == "app" else { throw InstallError.missingAppBundle }
    }

    nonisolated private static func writeScript(_ script: String, to url: URL, replacingOwnedScript: Bool) throws {
        let fileManager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let executablePermissions: [FileAttributeKey: Any] = [.posixPermissions: 0o755]
        if replacingOwnedScript {
            switch state(at: url, script: script) {
            case .occupied(let conflict): throw InstallError.occupied(conflict)
            case .needsUpdate:
                try script.write(to: url, atomically: true, encoding: .utf8)
                try fileManager.setAttributes(executablePermissions, ofItemAtPath: url.path)
                return
            case .installed, .notInstalled:
                return
            }
        }

        // Publish a complete executable without replacing a path that appeared
        // after the conflict check (including a dangling symbolic link).
        let temporary = directory.appendingPathComponent(".\(toolName)-\(UUID().uuidString)")
        try Data(script.utf8).write(to: temporary, options: .withoutOverwriting)
        defer {
            do { try fileManager.removeItem(at: temporary) }
            catch { NSLog("MuseEditor CLI staging cleanup failed: %@", error.localizedDescription) }
        }
        try fileManager.setAttributes(executablePermissions, ofItemAtPath: temporary.path)
        do {
            try fileManager.linkItem(at: temporary, to: url)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            guard state(at: url, script: script) == .installed else { throw InstallError.occupied(url) }
        }
    }

    nonisolated static func installState(
        appBundleURL: URL = Bundle.main.bundleURL,
        directory: URL = installDirectory,
        searchPath: String? = nil
    ) -> CommandLineToolInstallState {
        let destination = state(at: directory.appendingPathComponent(toolName), script: scriptContent(appBundleURL: appBundleURL))
        if destination == .notInstalled, let conflict = conflictingCommand(in: searchPath ?? processSearchPath) {
            return .occupied(conflict)
        }
        return destination
    }

    nonisolated private static func state(at url: URL, script: String) -> CommandLineToolInstallState {
        let fileManager = FileManager.default
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fileManager.attributesOfItem(atPath: url.path)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return .notInstalled
        } catch {
            return .occupied(url)
        }

        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber,
              size.intValue <= maximumScriptBytes,
              let installed = try? String(contentsOf: url, encoding: .utf8) else {
            return .occupied(url)
        }
        if installed == script && fileManager.isExecutableFile(atPath: url.path) {
            return .installed
        }
        if installed.hasPrefix("#!/bin/zsh\n\(ownershipMarker)\n") ||
            (url.lastPathComponent == legacyToolName && isLegacyScript(installed)) {
            return .needsUpdate
        }
        return .occupied(url)
    }

    nonisolated private static func isLegacyScript(_ script: String) -> Bool {
        guard script.hasPrefix("#!/bin/zsh\nset -e\n\napp_path='/Applications/Qeditor.app'\n") else { return false }
        // The shipped templates interpolate the installed app and wait directory paths.
        // Compare all other lines to the known versions so same-name scripts are left alone.
        let normalized = script.components(separatedBy: "\n").map { line in
            if line.hasPrefix("  app_path=") { return "  app_path=<path>" }
            if line.hasPrefix("wait_dir=") { return "wait_dir=<path>" }
            return line
        }.joined(separator: "\n")
        let digest = SHA256.hash(data: Data(normalized.utf8)).map { String(format: "%02x", $0) }.joined()
        return legacyScriptDigests.contains(digest)
    }

    /// `me -w` 等待时的轮询间隔、等待 MuseEditor 确认收到的上限、以及文件迟迟
    /// 没打开时提示用户的时机。协议细节见 `QeWaitCoordinator.swift`。
    nonisolated static let waitPollInterval = "0.2"
    nonisolated static let waitAcknowledgeTimeoutSeconds = 30
    nonisolated static let waitOpenHintSeconds = 15

    nonisolated static func scriptContent(
        appBundleURL: URL = Bundle.main.bundleURL,
        waitDirectory: URL = QeWaitCoordinator.defaultDirectory,
        openExecutableURL: URL? = nil,
        appRunningExecutableURL: URL? = nil
    ) -> String {
        let preferredAppPath = "/Applications/MuseEditor.app"
        let fallbackAppPath = appBundleURL.path
        let bundleIdentifier = "im.some.qeditor"
        let openCommand = openExecutableURL.map { singleQuotedShellString($0.path) } ?? "/usr/bin/open"
        let appRunningCommand = appRunningExecutableURL.map { singleQuotedShellString($0.path) } ?? "/usr/bin/pgrep"

        // 原始字符串：脚本里的 `$'\n'` 等反斜杠要原样落进 zsh。
        return #"""
        #!/bin/zsh
        \#(ownershipMarker)
        set -e

        app_path=\#(singleQuotedShellString(preferredAppPath))
        if [[ ! -d "$app_path" ]]; then
          app_path=\#(singleQuotedShellString(fallbackAppPath))
        fi
        if [[ -d "$app_path" ]]; then
          app_args=(-a "$app_path")
        else
          app_args=(-b \#(singleQuotedShellString(bundleIdentifier)))
        fi

        command_name="${0:t}"
        # -w / --wait：打开后阻塞，直到 MuseEditor 里对应的标签或窗口关闭。
        # 命令名以 _wait 结尾（例如软链 me_wait）时默认等待。
        wait_mode=0
        if [[ "${0:t}" == *_wait ]]; then
          wait_mode=1
        fi

        targets=()
        parse_options=1
        for arg in "$@"; do
          if (( parse_options )); then
            case "$arg" in
              -w|--wait) wait_mode=1; continue ;;
              --) parse_options=0; continue ;;
            esac
          fi
          targets+=("$arg")
        done

        if [[ ${#targets} -eq 0 ]]; then
          if [[ $wait_mode -eq 1 ]]; then
            print -u2 -- "usage: $command_name -w <file>..."
            exit 2
          fi
          exec \#(openCommand) "${app_args[@]}"
        fi

        tickets=()
        cleanup() {
          local ticket
          for ticket in "${tickets[@]}"; do
            /bin/rm -f -- "$ticket"
          done
        }
        trap 'cleanup; exit 130' INT
        trap 'cleanup; exit 143' TERM
        trap 'cleanup; exit 129' HUP

        fail() {
          print -u2 -- "${command_name}:$1"
          cleanup
          exit 1
        }

        ensure_app_launched() {
          \#(appRunningCommand) -x MuseEditor >/dev/null 2>&1 && return 0
          \#(openCommand) "${app_args[@]}" || return 1
          local deadline=$((SECONDS + 10))
          until \#(appRunningCommand) -x MuseEditor >/dev/null 2>&1; do
            (( SECONDS >= deadline )) && return 1
            /bin/sleep 0.1
          done
          # The app registers its URL scheme after the process starts.
          /bin/sleep 1
        }

        open_target() {
          local target="$1"
          if [[ "$target" == *"://"* || -e "$target" ]]; then
            \#(openCommand) "${app_args[@]}" "$target" || fail " could not open $target in MuseEditor"
            return
          fi

          if [[ "${target:h}" != /* || ! -d "${target:h}" || "$target" == */ ]]; then
            fail " the parent folder does not exist or the target is not a file: $target"
          fi
          if [[ -L "$target" ]]; then
            fail " cannot create a draft at a dangling symbolic link: $target"
          fi

          # Launch Services rejects nonexistent document paths. Pass a local
          # callback URL instead, percent-encoding each UTF-8 byte of the path.
          local bytes byte encoded=""
          bytes="$(printf '%s' "$target" | /usr/bin/od -An -v -tx1)" || fail " could not encode $target"
          for byte in ${=bytes}; do
            encoded+="%$byte"
          done
          ensure_app_launched || fail " could not launch MuseEditor"
          \#(openCommand) "${app_args[@]}" "qeditor://open?path=$encoded" || fail " could not open $target in MuseEditor"
        }

        if [[ $wait_mode -eq 0 ]]; then
          for target in "${targets[@]}"; do
            if [[ "$target" != /* && "$target" != *"://"* ]]; then
              target="$PWD/$target"
            fi
            open_target "$target"
          done
          exit 0
        fi

        # ---- wait mode ------------------------------------------------------
        # A ticket binds to the path even before a new draft is saved.
        wait_dir=\#(singleQuotedShellString(waitDirectory.path))
        poll_interval=\#(waitPollInterval)
        acknowledge_timeout=\#(waitAcknowledgeTimeoutSeconds)
        open_hint_after=\#(waitOpenHintSeconds)
        /bin/mkdir -p -- "$wait_dir"
        started_at=$SECONDS
        for target in "${targets[@]}"; do
          if [[ "$target" == *"://"* ]]; then
            open_target "$target"
            continue
          fi

          if [[ "$target" != /* ]]; then
            target="$PWD/$target"
          fi
          # :A = realpath(3)：/tmp → /private/tmp，$TMPDIR 的 /var → /private/var。
          resolved="${target:A}"
          if [[ "$resolved" == *$'\n'* ]]; then
            fail "cannot wait for a path that contains a newline"
          fi

          token="$(/usr/bin/uuidgen)"
          ticket="$wait_dir/$token.qewait"
          print -r -- "path=$resolved"$'\n'"client=$$" > "$wait_dir/.$token.tmp"
          /bin/mv -f -- "$wait_dir/.$token.tmp" "$ticket"
          tickets+=("$ticket")

          open_target "$target"
        done

        hinted=0
        while [[ ${#tickets} -gt 0 ]]; do
          pending=()
          for ticket in "${tickets[@]}"; do
            # 票据被 MuseEditor 删除 = 文档已关闭。
            [[ -e "$ticket" ]] || continue
            content=""
            { content="$(<"$ticket")" } 2>/dev/null || continue

            ticket_path="" editor="" opened=""
            for line in "${(@f)content}"; do
              case "$line" in
                path=*) ticket_path="${line#path=}" ;;
                editor=*) editor="${line#editor=}" ;;
                opened=*) opened="${line#opened=}" ;;
              esac
            done

            if [[ -z "$editor" ]]; then
              if (( SECONDS - started_at > acknowledge_timeout )); then
                fail "MuseEditor did not respond; make sure it is up to date and running"
              fi
            elif ! kill -0 "$editor" 2>/dev/null; then
              fail "MuseEditor quit before $ticket_path was closed"
            elif [[ "$opened" != 1 && $hinted -eq 0 ]] && (( SECONDS - started_at > open_hint_after )); then
              print -u2 -- "${command_name}:still waiting for MuseEditor to open $ticket_path (Ctrl-C to cancel)"
              hinted=1
            fi
            pending+=("$ticket")
          done
          tickets=("${pending[@]}")
          if [[ ${#tickets} -gt 0 ]]; then
            /bin/sleep "$poll_interval"
          fi
        done
        exit 0
        """#
    }

    nonisolated static func singleQuotedShellString(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

}
