import Foundation
import Testing
@testable import Qeditor

struct PerformanceReportTests {
    private static let sampleTime = Date(timeIntervalSince1970: 1_700_000_000)
    private static let installID = UUID()
    private static let episode = PerformanceCPUTrigger.Episode(duration: 3, peak: 75, average: 55)

    private func report(stacks: String = "Call graph: synthetic") throws -> PerformanceReport {
        try #require(PerformanceReport(installID: Self.installID, capturedAt: Self.sampleTime, surface: .foreground,
                                       episode: Self.episode, stacks: stacks))
    }

    @Test func encodesContractAndUsesUniqueReportIDs() throws {
        let report = try report()
        let request = try PerformanceReportClient.makeRequest(report)
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])

        #expect(request.url?.scheme == "https")
        #expect(request.url?.host == "og.niuwoai.com")
        #expect(request.url?.path == "/api/v1/public/telemetry/perf-reports")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(!request.httpShouldHandleCookies)
        #expect(json["app_id"] as? String == "museeditor")
        #expect(json["report_id"] as? String == report.reportID)
        #expect(json["install_id"] as? String == Self.installID.uuidString.lowercased())
        #expect(json["app_version"] as? String == Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        #expect(json["build"] as? String == Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        #expect(json["captured_at"] as? String == "2023-11-14T22:13:20Z")
        #expect(json["active_surface"] as? String == "museeditor.foreground")
        #expect(json["call_stacks_format"] as? String == "macos-sample-v1")
        #expect(json["call_stacks"] as? String == "Call graph: synthetic")
        #expect(json["threshold_percent"] as? Double == 30)
        #expect(json["sustained_seconds"] as? Double == 3)
        #expect(json["peak_cpu_percent"] as? Double == 75)
        #expect(json["average_cpu_percent"] as? Double == 55)
        #expect(json["sample_duration_seconds"] as? Int == 2)
        #expect(try self.report().reportID != report.reportID)
    }

    @Test func refusesAnOversizeEncodedReport() throws {
        let report = try report(stacks: String(repeating: "a", count: 8 * 1024 * 1024))
        #expect(throws: PerformanceReportClient.Failure.requestTooLarge) {
            try PerformanceReportClient.makeRequest(report)
        }
    }

    @Test func usesNoLocalAuthenticationOrStorage() {
        let settings = PerformanceReportClient.sessionConfiguration()
        #expect(!settings.httpShouldSetCookies)
        #expect(settings.httpCookieStorage == nil)
        #expect(settings.urlCredentialStorage == nil)
        #expect(settings.urlCache == nil)
        #expect(settings.timeoutIntervalForRequest < settings.timeoutIntervalForResource)
    }

    @Test func checksTheReceiptAgainstTheSubmittedReport() throws {
        let id = try report().reportID
        let success = Data(#"{"code":0,"accepted":true,"report_id":"\#(id)","duplicate":true}"#.utf8)
        try PerformanceReportClient.validateReceipt(success, reportID: id)

        let rejected = Data(#"{"code":1,"accepted":true,"report_id":"\#(id)"}"#.utf8)
        let notAccepted = Data(#"{"code":0,"accepted":false,"report_id":"\#(id)"}"#.utf8)
        for (body, expectedID) in [(success, "different"), (rejected, id), (notAccepted, id), (Data(count: 8193), id)] {
            #expect(throws: PerformanceReportClient.Failure.invalidReceipt) {
                try PerformanceReportClient.validateReceipt(body, reportID: expectedID)
            }
        }
    }

    @Test func uploadSurfacesRateLimit() async throws {
        let configuration = PerformanceReportClient.sessionConfiguration()
        configuration.protocolClasses = [RateLimitedPerformanceReportProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = PerformanceReportClient(session: session)
        let report = try report()
        await #expect(throws: PerformanceReportClient.Failure.httpStatus(429)) {
            try await client.upload(report)
        }
    }

    @MainActor @Test func sharingDefaultsToOffAndPersistsInTheProvidedDomain() throws {
        let domain = "im.some.qeditor.tests.performance.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let watchdog = PerformanceWatchdog(defaults: defaults)
        #expect(!watchdog.isEnabled)
        watchdog.setEnabled(true)
        #expect(PerformanceWatchdog(defaults: defaults).isEnabled)
        watchdog.setEnabled(false)
        #expect(!PerformanceWatchdog(defaults: defaults).isEnabled)
    }
}

private final class RateLimitedPerformanceReportProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
