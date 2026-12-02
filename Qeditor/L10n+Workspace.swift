import Foundation

nonisolated extension L10n {
    enum CloseTab {
        static let unsavedTitle = String(localized: "close-tab.unsaved-title", defaultValue: "Unsaved Changes")
        static func unsavedMessage(_ a1: String) -> String {
            let template = String(localized: "close-tab.unsaved-message", defaultValue: "Do you want to save the changes made to \"%@\"?")
            return String(format: template, a1)
        }
        static let save = String(localized: "close-tab.save", defaultValue: "Save")
        static let discard = String(localized: "close-tab.discard", defaultValue: "Discard")
        static let cancel = String(localized: "close-tab.cancel", defaultValue: "Cancel")
        static let saveFailedTitle = String(localized: "close-tab.save-failed-title", defaultValue: "Save Failed")
        static func saveFailedMessage(_ a1: String, _ a2: String) -> String {
            let template = String(localized: "close-tab.save-failed-message", defaultValue: "Could not save \"%1$@\": %2$@")
            return String(format: template, a1, a2)
        }
        static let ok = String(localized: "close-tab.ok", defaultValue: "OK")
    }

    enum FileOperation {
        static let errorTitle = String(localized: "file-operation.error-title", defaultValue: "File Operation Failed")

        static func missingParentFolder(_ path: String) -> String {
            let template = String(localized: "file-operation.missing-parent", defaultValue: "The parent folder does not exist: %@")
            return String(format: template, path)
        }
    }

    enum ContextCompression {
        static let compress = String(localized: "context-compression.compress", defaultValue: "Compress")
        static let compressing = String(localized: "context-compression.compressing", defaultValue: "Compressing…")
        static let compressHelp = String(localized: "context-compression.compress-help", defaultValue: "Summarize older messages to free context budget")
    }

}
