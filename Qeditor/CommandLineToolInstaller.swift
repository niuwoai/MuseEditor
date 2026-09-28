//
//  CommandLineToolInstaller.swift
//  Qeditor
//
//  Installs the small shell entry point (`qe`) used to open files in Qeditor
//  from Terminal.
//

import Foundation

enum CommandLineToolInstallState: Equatable {
    case installed
    case needsUpdate
    case notInstalled
}

enum CommandLineToolInstaller {
    enum InstallError: LocalizedError {
        case missingAppBundle
        case installerFailed(String)

        var errorDescription: String? {
            switch self {
            case .missingAppBundle:
                return "Could not locate the Qeditor app bundle."
            case .installerFailed(let message):
                return message.isEmpty ? "The command line tool could not be installed." : message
            }
        }
    }

    nonisolated static var toolName: String { "qe" }
    nonisolated static var installURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin/qe")
    }

    nonisolated static func install(appBundleURL: URL = Bundle.main.bundleURL) throws {
        guard appBundleURL.pathExtension == "app" else {
            throw InstallError.missingAppBundle
        }

        do {
            try writeScriptDirectly(appBundleURL: appBundleURL)
            return
        } catch {
            try writeScriptThroughUserShell(appBundleURL: appBundleURL)
        }
    }

    nonisolated private static func writeScriptDirectly(appBundleURL: URL) throws {
        let directoryURL = installURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
        try scriptContent(appBundleURL: appBundleURL)
            .write(to: installURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: installURL.path
        )
    }

    nonisolated private static func writeScriptThroughUserShell(appBundleURL: URL) throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("qeditor-cli-\(UUID().uuidString)")
        try scriptContent(appBundleURL: appBundleURL)
            .write(to: tempURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let installCommand = """
        /bin/mkdir -p \(singleQuotedShellString(installURL.deletingLastPathComponent().path))
        /bin/cp \(singleQuotedShellString(tempURL.path)) \(singleQuotedShellString(installURL.path))
        /bin/chmod 755 \(singleQuotedShellString(installURL.path))
        """

        try runUserShellScript(installCommand)
    }

    nonisolated static func installState(appBundleURL: URL = Bundle.main.bundleURL) -> CommandLineToolInstallState {
        guard FileManager.default.fileExists(atPath: installURL.path) else {
            return .notInstalled
        }

        guard let installedContent = try? String(contentsOf: installURL, encoding: .utf8),
              installedContent == scriptContent(appBundleURL: appBundleURL),
              FileManager.default.isExecutableFile(atPath: installURL.path) else {
            return .needsUpdate
        }

        return .installed
    }

    /// `qe -w` 等待时的轮询间隔、等待 Qeditor 确认收到的上限、以及文件迟迟
    /// 没打开时提示用户的时机。协议细节见 `QeWaitCoordinator.swift`。
    nonisolated static let waitPollInterval = "0.2"
    nonisolated static let waitAcknowledgeTimeoutSeconds = 30
    nonisolated static let waitOpenHintSeconds = 15

    nonisolated static func scriptContent(
        appBundleURL: URL = Bundle.main.bundleURL,
        waitDirectory: URL = QeWaitCoordinator.defaultDirectory
    ) -> String {
        let preferredAppPath = "/Applications/Qeditor.app"
        let fallbackAppPath = appBundleURL.path

        // 原始字符串：脚本里的 `$'\n'` 等反斜杠要原样落进 zsh。
        return #"""
        #!/bin/zsh
        set -e

        app_path=\#(singleQuotedShellString(preferredAppPath))
        if [[ ! -d "$app_path" ]]; then
          app_path=\#(singleQuotedShellString(fallbackAppPath))
        fi

        # qe -w / qe --wait：打开后阻塞，直到 Qeditor 里对应的标签或窗口关闭。
        # 命令名以 _wait 结尾（例如软链 qe_wait）时默认等待，便于写进 $EDITOR。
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
            print -u2 -- "usage: qe -w <file>..."
            exit 2
          fi
          exec /usr/bin/open -a "$app_path"
        fi

        if [[ $wait_mode -eq 0 ]]; then
          for target in "${targets[@]}"; do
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
          exit 0
        fi

        # ---- wait mode ------------------------------------------------------
        # 每个文件一张票据：path=<realpath> + client=<本进程 PID>。Qeditor 收到后
        # 写回 editor=<PID>，打开后写 opened=1，关闭后删除票据。
        wait_dir=\#(singleQuotedShellString(waitDirectory.path))
        poll_interval=\#(waitPollInterval)
        acknowledge_timeout=\#(waitAcknowledgeTimeoutSeconds)
        open_hint_after=\#(waitOpenHintSeconds)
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
          print -u2 -- "qe: $1"
          cleanup
          exit 1
        }

        /bin/mkdir -p -- "$wait_dir"
        started_at=$SECONDS
        for target in "${targets[@]}"; do
          if [[ "$target" == *"://"* ]]; then
            /usr/bin/open -a "$app_path" "$target"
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

          if ! /usr/bin/open -a "$app_path" "$target"; then
            fail "could not open $target in Qeditor"
          fi
        done

        hinted=0
        while [[ ${#tickets} -gt 0 ]]; do
          pending=()
          for ticket in "${tickets[@]}"; do
            # 票据被 Qeditor 删除 = 文档已关闭。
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
                fail "Qeditor did not respond; make sure it is up to date and running"
              fi
            elif ! kill -0 "$editor" 2>/dev/null; then
              fail "Qeditor quit before $ticket_path was closed"
            elif [[ "$opened" != 1 && $hinted -eq 0 ]] && (( SECONDS - started_at > open_hint_after )); then
              print -u2 -- "qe: still waiting for Qeditor to open $ticket_path (Ctrl-C to cancel)"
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

    nonisolated private static func runUserShellScript(_ shellScript: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e",
            "do shell script \(appleScriptStringLiteral(shellScript))"
        ]
        let output: EditorSubprocess.Output
        do {
            output = try EditorSubprocess.runSynchronously(process, timeout: 120)
        } catch {
            throw InstallError.installerFailed(error.localizedDescription)
        }
        guard output.exitStatus == 0, !output.timedOut else {
            let message = output.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
            throw InstallError.installerFailed(message)
        }
    }

    nonisolated private static func appleScriptStringLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }
}
