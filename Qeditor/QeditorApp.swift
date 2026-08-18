import AppKit
import SwiftUI

@main
struct QeditorApp: App {
    @NSApplicationDelegateAdaptor(QeditorAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            QeditorLaunchBridge()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.presented)

        DocumentGroup(newDocument: QeditorDocument.makeDefault()) { file in
            QeditorDocumentView(document: file.$document)
                .environmentObject(EditorPreferences.shared)
        }
        .commands {
            QeditorCommands()
        }
        .defaultLaunchBehavior(.suppressed)

        Settings {
            QeditorSettingsView()
                .environmentObject(EditorPreferences.shared)
        }
    }
}

final class QeditorAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
#if !DEBUG
        AppUpdateController.shared.start()
#endif
    }
}

private struct QeditorLaunchBridge: View {
    @Environment(\.newDocument) private var newDocument
    @State private var didLaunch = false

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .background {
                LaunchWindowReader { window in
                    launchDocument(from: window)
                }
            }
    }

    private func launchDocument(from launchWindow: NSWindow) {
        guard !didLaunch else {
            return
        }
        didLaunch = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            let hasDocumentWindow = NSApp.windows.contains {
                $0 !== launchWindow && $0.isVisible
            }
            if !hasDocumentWindow {
                newDocument(QeditorDocument.makeDefault())
            }
            launchWindow.close()
        }
    }
}

private struct LaunchWindowReader: NSViewRepresentable {
    let onResolve: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else {
                return
            }
            onResolve(window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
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
