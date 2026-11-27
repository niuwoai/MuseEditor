import Foundation
import os

@MainActor
final class PerformanceWatchdog {
    static let shared = PerformanceWatchdog(defaults: QeditorPreferences.defaults)
    static let enabledPreferenceKey = "diagnostics.performanceReportsEnabled"
    private static let installIDKey = "diagnostics.performanceInstallID"
    private nonisolated static let rateLimitPause: TimeInterval = 24 * 60 * 60
    private nonisolated static let logger = Logger(subsystem: "im.some.qeditor", category: "performance")

    private let defaults: UserDefaults
    private var hasLaunched = false
    private var surface = PerformanceSurface.background
    private var trigger: PerformanceCPUTrigger?
    private var worker: Task<PerformanceCPUTrigger, Never>?

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var isEnabled: Bool { defaults.bool(forKey: Self.enabledPreferenceKey) }

    func start(isActive: Bool) {
        guard !QeditorPreferences.isRunningUnderXCTest else { return }
        hasLaunched = true
        setActive(isActive)
        startIfNeeded()
    }

    func setActive(_ isActive: Bool) {
        surface = isActive ? .foreground : .background
    }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.enabledPreferenceKey)
        if enabled {
            startIfNeeded()
        } else {
            worker?.cancel()
        }
    }

    func stop() {
        hasLaunched = false
        worker?.cancel()
    }

    private func startIfNeeded() {
        guard hasLaunched, isEnabled, worker == nil else { return }
        var policy = trigger ?? PerformanceCPUTrigger(startedAt: PerformanceCPUTrigger.monotonicTime)
        policy.resetBaseline()
        let initialPolicy = policy
        let task = Task.detached(priority: .utility) { [self] in
            await Self.run(initialPolicy, watchdog: self)
        }
        worker = task
        Task { [weak self] in
            let updatedPolicy = await task.value
            guard let self else { return }
            self.trigger = updatedPolicy
            self.worker = nil
            self.startIfNeeded()
        }
    }

    private var canCollect: Bool {
        hasLaunched && isEnabled && worker?.isCancelled == false && !Task.isCancelled
    }

    private func captureSurface() -> PerformanceSurface? {
        canCollect ? surface : nil
    }

    private func report(capturedAt: Date, surface: PerformanceSurface,
                        episode: PerformanceCPUTrigger.Episode, stacks: String) -> PerformanceReport? {
        guard canCollect else { return nil }
        let storedID = defaults.string(forKey: Self.installIDKey).flatMap(UUID.init(uuidString:))
        let id = storedID ?? UUID()
        guard let report = PerformanceReport(installID: id, capturedAt: capturedAt, surface: surface,
                                             episode: episode, stacks: stacks) else { return nil }
        if storedID == nil { defaults.set(report.installID, forKey: Self.installIDKey) }
        return report
    }

    private nonisolated static func run(_ initialPolicy: PerformanceCPUTrigger,
                                        watchdog: PerformanceWatchdog) async -> PerformanceCPUTrigger {
        var policy = initialPolicy
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(PerformanceCPUTrigger.sampleInterval)) }
            catch { break }
            guard !Task.isCancelled else { break }
            guard let episode = policy.observe(.current()) else { continue }
            guard let surface = await watchdog.captureSurface() else { break }
            let capturedAt = Date()
            do {
                if let stacks = try await PerformanceStackCapture.capture(),
                   let report = await watchdog.report(capturedAt: capturedAt, surface: surface,
                                                       episode: episode, stacks: stacks) {
                    try await PerformanceReportClient.live.upload(report)
                }
            } catch PerformanceReportClient.Failure.httpStatus(429) {
                policy.deferUntil(PerformanceCPUTrigger.monotonicTime + rateLimitPause)
                logger.notice("Performance reporting paused after a rate-limit response")
            } catch {
                if !Task.isCancelled { logger.notice("Performance report capture or delivery failed") }
            }
            policy.resetBaseline()
        }
        return policy
    }
}
