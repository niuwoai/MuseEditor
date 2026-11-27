import Foundation

nonisolated enum PerformanceSurface: String, Encodable, Sendable {
    case foreground = "museeditor.foreground"
    case background = "museeditor.background"
}

nonisolated struct PerformanceReport: Encodable, Sendable {
    let reportID = UUID().uuidString.lowercased()
    let installID: String
    let appID = "museeditor"
    let appVersion: String
    let build: String
    let osVersion: String
    let arch: String
    let capturedAt: Date
    let activeSurface: PerformanceSurface
    let thresholdPercent = PerformanceCPUTrigger.thresholdPercent
    let sustainedSeconds: Double
    let peakCPUPercent: Double
    let averageCPUPercent: Double
    let sampleDurationSeconds = PerformanceStackCapture.durationSeconds
    let callStacksFormat = "macos-sample-v1"
    let callStacks: String

    init?(installID: UUID, capturedAt: Date, surface: PerformanceSurface,
          episode: PerformanceCPUTrigger.Episode, stacks: String, bundle: Bundle = .main) {
        guard let appVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !appVersion.isEmpty, !build.isEmpty, !stacks.isEmpty else { return nil }
        self.installID = installID.uuidString.lowercased()
        self.appVersion = appVersion
        self.build = build
        self.capturedAt = capturedAt
        activeSurface = surface
        sustainedSeconds = episode.duration
        peakCPUPercent = episode.peak
        averageCPUPercent = episode.average
        callStacks = stacks
        let os = ProcessInfo.processInfo.operatingSystemVersion
        osVersion = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        #if arch(arm64)
        arch = "arm64"
        #elseif arch(x86_64)
        arch = "x86_64"
        #else
        arch = "unknown"
        #endif
    }

    enum CodingKeys: String, CodingKey {
        case reportID = "report_id"
        case installID = "install_id"
        case appID = "app_id"
        case appVersion = "app_version"
        case build, arch
        case osVersion = "os_version"
        case capturedAt = "captured_at"
        case activeSurface = "active_surface"
        case thresholdPercent = "threshold_percent"
        case sustainedSeconds = "sustained_seconds"
        case peakCPUPercent = "peak_cpu_percent"
        case averageCPUPercent = "average_cpu_percent"
        case sampleDurationSeconds = "sample_duration_seconds"
        case callStacksFormat = "call_stacks_format"
        case callStacks = "call_stacks"
    }
}

nonisolated struct PerformanceReportClient: Sendable {
    private static let endpoint = URL(string: "https://og.niuwoai.com/api/v1/public/telemetry/perf-reports")!
    private static let maximumRequestBytes = 8 * 1024 * 1024
    private static let maximumReceiptBytes = 8 * 1024
    private static let requestTimeout: TimeInterval = 15
    private static let resourceTimeout: TimeInterval = 30
    static let live = Self(session: URLSession(configuration: sessionConfiguration(), delegate: RefuseRedirects(), delegateQueue: nil))

    private let session: URLSession

    init(session: URLSession) {
        self.session = session
    }

    func upload(_ report: PerformanceReport) async throws {
        try Task.checkCancellation()
        let request = try Self.makeRequest(report)
        try Task.checkCancellation()
        let (bytes, response) = try await session.bytes(for: request)
        // Cancels a response that fails validation or exceeds the receipt budget.
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse else { throw Failure.invalidReceipt }
        guard response.statusCode == 200 || response.statusCode == 202 else {
            throw Failure.httpStatus(response.statusCode)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < Self.maximumReceiptBytes else { throw Failure.invalidReceipt }
            data.append(byte)
        }
        try Self.validateReceipt(data, reportID: report.reportID)
    }

    static func makeRequest(_ report: PerformanceReport) throws -> URLRequest {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = try encoder.encode(report)
        guard body.count <= maximumRequestBytes else { throw Failure.requestTooLarge }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    static func validateReceipt(_ data: Data, reportID: String) throws {
        guard data.count <= maximumReceiptBytes,
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              receipt.code == 0, receipt.accepted, receipt.reportID == reportID else {
            throw Failure.invalidReceipt
        }
    }

    static func sessionConfiguration() -> URLSessionConfiguration {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        settings.timeoutIntervalForRequest = requestTimeout
        settings.timeoutIntervalForResource = resourceTimeout
        return settings
    }

    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let serverTrust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            completionHandler(serverTrust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            urlSession(session, didReceive: challenge, completionHandler: completionHandler)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    enum Failure: Error, Equatable {
        case httpStatus(Int)
        case requestTooLarge
        case invalidReceipt
    }

    private struct Receipt: Decodable {
        let code: Int
        let accepted: Bool
        let reportID: String

        enum CodingKeys: String, CodingKey {
            case code, accepted
            case reportID = "report_id"
        }
    }
}
