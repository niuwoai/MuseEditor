import AppKit
import SwiftUI

@main
struct QeditorApp: App {
    @NSApplicationDelegateAdaptor(QeditorAppDelegate.self) private var appDelegate

    var body: some Scene {
        DocumentGroup(newDocument: QeditorDocument.makeDefault()) { file in
            QeditorDocumentView(document: file.$document)
                .environmentObject(EditorPreferences.shared)
        }
        .commands {
            QeditorCommands()
        }

        Settings {
            QeditorSettingsView()
                .environmentObject(EditorPreferences.shared)
        }
    }
}

final class QeditorAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
        AppUpdateController.shared.start()
    }
}

private struct QeditorCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(L10n.checkForUpdates) {
                AppUpdateController.shared.checkForUpdates()
            }
        }
    }
}
