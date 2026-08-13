import Foundation
import Sparkle

@MainActor
final class AppUpdateController: NSObject {
    static let shared = AppUpdateController()

    private lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: false,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
    private var hasStarted = false

    private override init() {
        super.init()
    }

    func start() {
        guard !hasStarted, !isRunningTests else { return }
        updaterController.startUpdater()
        hasStarted = true
    }

    func checkForUpdates() {
        guard !isRunningTests else { return }
        start()
        updaterController.checkForUpdates(nil)
    }

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}
