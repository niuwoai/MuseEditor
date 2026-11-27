import XCTest
@testable import Qeditor

final class PerformanceCPUTriggerTests: XCTestCase {
    private typealias Sample = PerformanceCPUTrigger.Sample

    func testStartupGraceAndTimeWeightedEpisode() throws {
        var trigger = PerformanceCPUTrigger(startedAt: 100)
        XCTAssertNil(trigger.observe(Sample(uptime: 119, cpuSeconds: 0)))
        // The interval ending at the grace deadline must not count.
        XCTAssertNil(trigger.observe(Sample(uptime: 120, cpuSeconds: 1)))
        XCTAssertNil(trigger.observe(Sample(uptime: 120.5, cpuSeconds: 1.25)))
        XCTAssertNil(trigger.observe(Sample(uptime: 121, cpuSeconds: 1.5)))
        let episode = try XCTUnwrap(trigger.observe(Sample(uptime: 123, cpuSeconds: 4)))
        XCTAssertEqual(episode.duration, 3)
        XCTAssertEqual(episode.peak, 125)
        XCTAssertEqual(episode.average, 100)
    }

    func testExactThresholdBreaksContinuity() {
        var trigger = PerformanceCPUTrigger(startedAt: 0)
        XCTAssertNil(trigger.observe(Sample(uptime: 20, cpuSeconds: 0)))
        XCTAssertNil(trigger.observe(Sample(uptime: 21, cpuSeconds: 0.5)))
        XCTAssertNil(trigger.observe(Sample(uptime: 23.5, cpuSeconds: 1.25)))
        XCTAssertNil(trigger.observe(Sample(uptime: 24.5, cpuSeconds: 1.75)))
        XCTAssertNil(trigger.observe(Sample(uptime: 25.5, cpuSeconds: 2.25)))
        XCTAssertNotNil(trigger.observe(Sample(uptime: 26.5, cpuSeconds: 2.75)))
    }

    func testGapGreaterThanMaximumBreaksContinuity() {
        var trigger = PerformanceCPUTrigger(startedAt: 0)
        XCTAssertNil(observeBusy(at: 20, with: &trigger))
        XCTAssertNil(observeBusy(at: 21, with: &trigger))
        XCTAssertNil(observeBusy(at: 23.75, with: &trigger))
        // The full 2.5-second maximum interval can count, starting from the new baseline.
        XCTAssertNil(observeBusy(at: 26.25, with: &trigger))
        XCTAssertNotNil(observeBusy(at: 26.75, with: &trigger))
    }

    func testInvalidSamplesRequireAFreshBaseline() {
        let cases: [(String, Sample?)] = [
            ("missing", nil),
            ("negative CPU", Sample(uptime: 23, cpuSeconds: -1)),
            ("infinite CPU", Sample(uptime: 23, cpuSeconds: .infinity)),
            ("NaN uptime", Sample(uptime: .nan, cpuSeconds: 23)),
            ("infinite uptime", Sample(uptime: .infinity, cpuSeconds: 23)),
            ("equal uptime", Sample(uptime: 22, cpuSeconds: 23)),
            ("reversed uptime", Sample(uptime: 21, cpuSeconds: 23)),
        ]
        for (name, invalid) in cases {
            var trigger = PerformanceCPUTrigger(startedAt: 0)
            for uptime in 20...22 {
                XCTAssertNil(observeBusy(at: Double(uptime), with: &trigger), name)
            }
            XCTAssertNil(trigger.observe(invalid), name)
            for uptime in 24...26 {
                XCTAssertNil(observeBusy(at: Double(uptime), with: &trigger), name)
            }
            XCTAssertNotNil(observeBusy(at: 27, with: &trigger), name)
        }
    }

    func testRegressedCPUCounterBreaksContinuity() {
        var trigger = PerformanceCPUTrigger(startedAt: 0)
        for uptime in 20...22 {
            XCTAssertNil(observeBusy(at: Double(uptime), with: &trigger))
        }
        for offset in 0...2 {
            XCTAssertNil(trigger.observe(Sample(uptime: 23 + Double(offset), cpuSeconds: Double(offset))))
        }
        XCTAssertNotNil(trigger.observe(Sample(uptime: 26, cpuSeconds: 3)))
    }

    func testCooldownAndDeferralOnlyMoveEligibilityLater() {
        var trigger = PerformanceCPUTrigger(startedAt: 0)
        assertEpisode(startingAt: 20, with: &trigger)
        trigger.deferUntil(100)
        trigger.resetBaseline()
        for uptime in 619...625 {
            XCTAssertNil(observeBusy(at: Double(uptime), with: &trigger))
        }
        XCTAssertNotNil(observeBusy(at: 626, with: &trigger))

        trigger.deferUntil(1_300)
        trigger.deferUntil(1_250)
        trigger.deferUntil(.infinity)
        trigger.resetBaseline()
        for uptime in 1_296...1_299 {
            XCTAssertNil(observeBusy(at: Double(uptime), with: &trigger))
        }
        assertEpisode(startingAt: 1_300, with: &trigger)
    }

    func testRollingLimitRetainsHistoryAcrossBaselineResets() {
        var trigger = PerformanceCPUTrigger(startedAt: 0)
        for attempt in 0..<30 {
            assertEpisode(startingAt: 20 + Double(attempt) * 603, with: &trigger)
            trigger.resetBaseline()
        }
        for uptime in 18_110...18_114 {
            XCTAssertNil(observeBusy(at: Double(uptime), with: &trigger))
        }
        for uptime in 86_419...86_422 {
            XCTAssertNil(observeBusy(at: Double(uptime), with: &trigger))
        }
        assertEpisode(startingAt: 86_423, with: &trigger)
        // Only the oldest attempt expired. The next attempt waits for the second timestamp to age out.
        for uptime in 87_023...87_025 {
            XCTAssertNil(observeBusy(at: Double(uptime), with: &trigger))
        }
        assertEpisode(startingAt: 87_026, with: &trigger)
    }

    private func observeBusy(at uptime: TimeInterval, with trigger: inout PerformanceCPUTrigger)
        -> PerformanceCPUTrigger.Episode? {
        trigger.observe(Sample(uptime: uptime, cpuSeconds: uptime))
    }

    private func assertEpisode(startingAt uptime: TimeInterval, with trigger: inout PerformanceCPUTrigger,
                               file: StaticString = #filePath, line: UInt = #line) {
        for offset in 0...2 {
            XCTAssertNil(observeBusy(at: uptime + Double(offset), with: &trigger), file: file, line: line)
        }
        XCTAssertNotNil(observeBusy(at: uptime + 3, with: &trigger), file: file, line: line)
    }
}
