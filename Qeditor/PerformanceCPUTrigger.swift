import Darwin
import Foundation

nonisolated struct PerformanceCPUTrigger {
    static let thresholdPercent = 30.0
    static let sampleInterval: TimeInterval = 1

    private static let sustainedTime: TimeInterval = 3
    private static let startupGrace: TimeInterval = 20
    private static let maxInterval: TimeInterval = 2.5
    private static let cooldown: TimeInterval = 600
    private static let rollingWindow: TimeInterval = 24 * 60 * 60
    private static let attemptLimit = 30

    static var monotonicTime: TimeInterval {
        // This clock advances during sleep, so a sleep gap can break continuity.
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    struct Sample: Sendable {
        let uptime: TimeInterval
        let cpuSeconds: TimeInterval

        static func current() -> Self? {
            // RUSAGE_SELF covers this process and excludes child processes.
            var usage = rusage()
            guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
            let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
            let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
            return Self(uptime: PerformanceCPUTrigger.monotonicTime, cpuSeconds: user + system)
        }
    }

    struct Episode: Sendable {
        let duration: TimeInterval
        let peak: Double
        let average: Double
    }

    private let startedAt: TimeInterval
    private var eligibleAt: TimeInterval
    private var previous: Sample?
    private var duration: TimeInterval = 0
    private var busySeconds: TimeInterval = 0
    private var peak: Double = 0
    private var recentAttempts: [TimeInterval] = []

    init(startedAt: TimeInterval) {
        self.startedAt = startedAt
        eligibleAt = startedAt + Self.startupGrace
    }

    mutating func observe(_ sample: Sample?) -> Episode? {
        guard let sample, sample.uptime.isFinite, sample.uptime >= startedAt,
              sample.cpuSeconds.isFinite, sample.cpuSeconds >= 0 else {
            resetBaseline()
            return nil
        }
        let baseline = previous
        previous = sample
        guard let baseline, baseline.uptime >= eligibleAt else {
            clearEpisode()
            return nil
        }

        let elapsed = sample.uptime - baseline.uptime
        guard elapsed > 0 else {
            resetBaseline()
            return nil
        }
        let cpu = sample.cpuSeconds - baseline.cpuSeconds
        let percent = cpu / elapsed * 100
        guard elapsed <= Self.maxInterval, percent.isFinite, percent > Self.thresholdPercent else {
            clearEpisode()
            return nil
        }

        duration += elapsed
        busySeconds += cpu
        peak = max(peak, percent)
        guard duration >= Self.sustainedTime else { return nil }

        let episode = Episode(duration: duration, peak: peak, average: busySeconds / duration * 100)
        recentAttempts.removeAll { sample.uptime - $0 >= Self.rollingWindow }
        recentAttempts.append(sample.uptime)
        eligibleAt = sample.uptime + Self.cooldown
        if recentAttempts.count >= Self.attemptLimit, let oldest = recentAttempts.first {
            eligibleAt = max(eligibleAt, oldest + Self.rollingWindow)
        }
        resetBaseline()
        return episode
    }

    mutating func resetBaseline() {
        previous = nil
        clearEpisode()
    }

    mutating func deferUntil(_ uptime: TimeInterval) {
        guard uptime.isFinite, uptime > eligibleAt else { return }
        eligibleAt = uptime
        resetBaseline()
    }

    private mutating func clearEpisode() {
        duration = 0
        busySeconds = 0
        peak = 0
    }
}
