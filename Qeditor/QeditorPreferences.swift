import Darwin
import Foundation

/// Shared local preferences. Hosted tests must be isolated in optimized builds too.
nonisolated enum QeditorPreferences {
    static let isRunningUnderXCTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    private static let testRunID = UUID().uuidString
    private static let testSuiteName = "im.some.qeditor.tests.\(testRunID)"
    static let testDataDirectory: URL? = isRunningUnderXCTest
        ? FileManager.default.temporaryDirectory.appendingPathComponent("QeditorTests-\(testRunID)", isDirectory: true)
        : nil

    static let defaults: UserDefaults = {
        guard isRunningUnderXCTest else {
            return .standard
        }
        guard let defaults = UserDefaults(suiteName: testSuiteName) else {
            preconditionFailure("Unable to create isolated XCTest preferences")
        }
        defaults.removePersistentDomain(forName: testSuiteName)
        atexit { QeditorPreferences.cleanUpTestStorage() }
        return defaults
    }()

    private static func cleanUpTestStorage() {
        defaults.removePersistentDomain(forName: testSuiteName)
        defaults.synchronize()
        // Only this process's generated fixtures are removed; never scan other runs.
        guard let directory = testDataDirectory,
              FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            NSLog("Qeditor XCTest fixture cleanup failed: %@", error.localizedDescription)
        }
    }
}
