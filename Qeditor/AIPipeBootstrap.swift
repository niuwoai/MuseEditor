//
//  AIPipeBootstrap.swift
//  Qeditor
//
//  Keeps AIPipe crash/log reporting optional at runtime. Release builds
//  compile the API configuration from a generated DerivedData source file;
//  credentials are never committed to the repository.
//

import AppKit
import Foundation

final class QeditorAppDelegate: NSObject, NSApplicationDelegate {
    private var isFlushingBeforeTermination = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isRunningUnderXCTest else { return }
        Task.detached(priority: .utility) {
            Self.refreshExistingCommandLineToolIfNeeded()
        }
        QeWaitCoordinator.shared.start()
        AIPipeBootstrap.initialize()
        PerformanceWatchdog.shared.start(isActive: NSApp.isActive)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        PerformanceWatchdog.shared.setActive(true)
    }

    func applicationDidResignActive(_ notification: Notification) {
        PerformanceWatchdog.shared.setActive(false)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.isFileURL {
                NSWorkspace.shared.open(url)
            } else {
                QeditorExternalOpenRouter.shared.enqueue(url)
            }
        }
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        for filename in filenames {
            NSWorkspace.shared.open(URL(fileURLWithPath: filename))
        }
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationWillTerminate(_ notification: Notification) {
        PerformanceWatchdog.shared.stop()
        // 放行所有 `qe -w` 等待方：Qeditor 退出等同于文档全部关闭。
        QeWaitCoordinator.shared.releaseAllForTermination()
        AIPipe.flush()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isFlushingBeforeTermination else { return .terminateLater }
        guard AppTerminationGuard.shouldAllowTermination(
            appStates: EditorAppStateRegistry.shared.appStatesForTerminationCheck
        ) else {
            return .terminateCancel
        }
        isFlushingBeforeTermination = true
        AIPipe.flush()
        return .terminateNow
    }

    private static var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private nonisolated static func refreshExistingCommandLineToolIfNeeded() {
        do {
            try CommandLineToolInstaller.refreshExistingInstallation()
        } catch {
            NSLog("MuseEditor command-line tool refresh failed: %@", error.localizedDescription)
        }
    }
}

enum AIPipeBootstrap {
    private static let defaultEndpoint = "https://17push.com/api/v1"

    static func initialize(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        compiledConfiguration: AIPipeBuildConfiguration = .generated,
        infoDictionary: [String: Any] = Bundle.main.infoDictionary ?? [:],
        reportingInitializer: (AIPipeConfig) -> Void = { config in
            AIPipe.initialize(with: config)
            AIPipe.log(withLevel: "INFO", content: "Qeditor started")
        }
    ) {
        guard let apiKey = firstNonEmpty(
            environment["AIPIPE_API_KEY"],
            compiledConfiguration.apiKey,
            infoDictionary["AIPipeAPIKey"] as? String
        ) else {
            return
        }

        let endpoint = firstNonEmpty(
            environment["AIPIPE_ENDPOINT"],
            compiledConfiguration.endpoint,
            infoDictionary["AIPipeEndpoint"] as? String
        ) ?? defaultEndpoint

        let config = AIPipeConfig.default()
        config.apiKey = apiKey
        config.endpoint = endpoint
        config.source = "macos"
        config.format = "macos"
        config.topic = firstNonEmpty(
            environment["AIPIPE_TOPIC"],
            compiledConfiguration.topic,
            infoDictionary["AIPipeTopic"] as? String
        )
        config.enabled = true
        reportingInitializer(config)
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        for value in values {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty, !isUnexpandedBuildSetting(trimmed) {
                return trimmed
            }
        }
        return nil
    }

    private static func isUnexpandedBuildSetting(_ value: String) -> Bool {
        value.hasPrefix("$(") && value.hasSuffix(")")
    }
}

struct AIPipeBuildConfiguration {
    let apiKey: String
    let endpoint: String
    let topic: String

    static let empty = AIPipeBuildConfiguration(apiKey: "", endpoint: "", topic: "")

    static var generated: AIPipeBuildConfiguration {
        AIPipeBuildConfiguration(
            apiKey: AIPipeGeneratedBuildConfiguration.apiKey,
            endpoint: AIPipeGeneratedBuildConfiguration.endpoint,
            topic: AIPipeGeneratedBuildConfiguration.topic
        )
    }
}
