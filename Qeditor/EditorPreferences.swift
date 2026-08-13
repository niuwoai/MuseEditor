import AppKit
import Foundation

enum QeditorPreferenceKey {
    static let appearance = "qeditor.appearance"
    static let fontName = "qeditor.font-name"
    static let fontSize = "qeditor.font-size"
    static let showsLineNumbers = "qeditor.shows-line-numbers"
    static let wordWrap = "qeditor.word-wrap"
    static let indentWidth = "qeditor.indent-width"
    static let insertsSpaces = "qeditor.inserts-spaces"
    static let trimsTrailingWhitespace = "qeditor.trims-trailing-whitespace"
    static let ensuresFinalNewline = "qeditor.ensures-final-newline"
    static let defaultEncoding = "qeditor.default-encoding"
    static let defaultLineEnding = "qeditor.default-line-ending"
}

enum QeditorAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var colorScheme: NSAppearance.Name? {
        switch self {
        case .system: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
    }

    var title: String {
        switch self {
        case .system: L10n.appearanceSystem
        case .light: L10n.appearanceLight
        case .dark: L10n.appearanceDark
        }
    }
}

enum QeditorTextEncoding: String, CaseIterable, Identifiable {
    case utf8
    case utf16
    case isoLatin1

    var id: String { rawValue }

    var foundationEncoding: String.Encoding {
        switch self {
        case .utf8: .utf8
        case .utf16: .utf16
        case .isoLatin1: .isoLatin1
        }
    }

    var title: String {
        switch self {
        case .utf8: "UTF-8"
        case .utf16: "UTF-16"
        case .isoLatin1: "ISO Latin 1"
        }
    }

    static let detectionOrder: [Self] = [.utf8, .utf16, .isoLatin1]
}

enum QeditorLineEnding: String, CaseIterable, Identifiable {
    case lf
    case crlf
    case cr

    var id: String { rawValue }

    var sequence: String {
        switch self {
        case .lf: "\n"
        case .crlf: "\r\n"
        case .cr: "\r"
        }
    }

    var title: String {
        switch self {
        case .lf: "LF"
        case .crlf: "CRLF"
        case .cr: "CR"
        }
    }

    static func detect(in text: String) -> Self {
        if text.contains("\r\n") { return .crlf }
        if text.contains("\r") { return .cr }
        return .lf
    }
}

@MainActor
final class EditorPreferences: ObservableObject {
    static let shared = EditorPreferences()

    @Published var appearance: QeditorAppearance { didSet { save(appearance.rawValue, QeditorPreferenceKey.appearance) } }
    @Published var fontName: String { didSet { save(fontName, QeditorPreferenceKey.fontName) } }
    @Published var fontSize: Double { didSet { save(fontSize, QeditorPreferenceKey.fontSize) } }
    @Published var showsLineNumbers: Bool { didSet { save(showsLineNumbers, QeditorPreferenceKey.showsLineNumbers) } }
    @Published var wordWrap: Bool { didSet { save(wordWrap, QeditorPreferenceKey.wordWrap) } }
    @Published var indentWidth: Int { didSet { save(indentWidth, QeditorPreferenceKey.indentWidth) } }
    @Published var insertsSpaces: Bool { didSet { save(insertsSpaces, QeditorPreferenceKey.insertsSpaces) } }
    @Published var trimsTrailingWhitespace: Bool { didSet { save(trimsTrailingWhitespace, QeditorPreferenceKey.trimsTrailingWhitespace) } }
    @Published var ensuresFinalNewline: Bool { didSet { save(ensuresFinalNewline, QeditorPreferenceKey.ensuresFinalNewline) } }
    @Published var defaultEncoding: QeditorTextEncoding { didSet { save(defaultEncoding.rawValue, QeditorPreferenceKey.defaultEncoding) } }
    @Published var defaultLineEnding: QeditorLineEnding { didSet { save(defaultLineEnding.rawValue, QeditorPreferenceKey.defaultLineEnding) } }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = QeditorAppearance(rawValue: defaults.string(forKey: QeditorPreferenceKey.appearance) ?? "") ?? .system
        fontName = defaults.string(forKey: QeditorPreferenceKey.fontName) ?? "SFMono-Regular"
        fontSize = defaults.object(forKey: QeditorPreferenceKey.fontSize) as? Double ?? 14
        showsLineNumbers = defaults.object(forKey: QeditorPreferenceKey.showsLineNumbers) as? Bool ?? true
        wordWrap = defaults.object(forKey: QeditorPreferenceKey.wordWrap) as? Bool ?? false
        indentWidth = defaults.object(forKey: QeditorPreferenceKey.indentWidth) as? Int ?? 4
        insertsSpaces = defaults.object(forKey: QeditorPreferenceKey.insertsSpaces) as? Bool ?? true
        trimsTrailingWhitespace = defaults.object(forKey: QeditorPreferenceKey.trimsTrailingWhitespace) as? Bool ?? false
        ensuresFinalNewline = defaults.object(forKey: QeditorPreferenceKey.ensuresFinalNewline) as? Bool ?? false
        defaultEncoding = QeditorTextEncoding(rawValue: defaults.string(forKey: QeditorPreferenceKey.defaultEncoding) ?? "") ?? .utf8
        defaultLineEnding = QeditorLineEnding(rawValue: defaults.string(forKey: QeditorPreferenceKey.defaultLineEnding) ?? "") ?? .lf
    }

    var editorFont: NSFont {
        NSFont(name: fontName, size: fontSize) ?? .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    func applyAppearance() {
        NSApp.appearance = appearance.colorScheme.map(NSAppearance.init(named:)) ?? nil
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }
}
