import SwiftUI
import UniformTypeIdentifiers

struct QeditorDocument: FileDocument {
    static let readableContentTypes: [UTType] = [
        .plainText,
        .sourceCode,
        .json,
        .xml,
        .html,
        .propertyList,
        .commaSeparatedText,
    ]

    static let writableContentTypes: [UTType] = [.plainText]

    var text: String
    var encoding: QeditorTextEncoding
    var lineEnding: QeditorLineEnding
    var trimsTrailingWhitespace: Bool
    var ensuresFinalNewline: Bool

    nonisolated static func makeDefault(defaults: UserDefaults = .standard) -> Self {
        Self(
            encoding: QeditorTextEncoding(
                rawValue: defaults.string(forKey: QeditorPreferenceKey.defaultEncoding) ?? ""
            ) ?? .utf8,
            lineEnding: QeditorLineEnding(
                rawValue: defaults.string(forKey: QeditorPreferenceKey.defaultLineEnding) ?? ""
            ) ?? .lf,
            trimsTrailingWhitespace: defaults.object(
                forKey: QeditorPreferenceKey.trimsTrailingWhitespace
            ) as? Bool ?? false,
            ensuresFinalNewline: defaults.object(
                forKey: QeditorPreferenceKey.ensuresFinalNewline
            ) as? Bool ?? false
        )
    }

    init(
        text: String = "",
        encoding: QeditorTextEncoding = .utf8,
        lineEnding: QeditorLineEnding = .lf,
        trimsTrailingWhitespace: Bool = false,
        ensuresFinalNewline: Bool = false
    ) {
        self.text = text
        self.encoding = encoding
        self.lineEnding = lineEnding
        self.trimsTrailingWhitespace = trimsTrailingWhitespace
        self.ensuresFinalNewline = ensuresFinalNewline
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let decoded = try Self.decode(data)
        text = decoded.text
        encoding = decoded.encoding
        lineEnding = QeditorLineEnding.detect(in: decoded.text)
        trimsTrailingWhitespace = false
        ensuresFinalNewline = false
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let prepared = Self.prepareForSave(
            text,
            lineEnding: lineEnding,
            trimsTrailingWhitespace: trimsTrailingWhitespace,
            ensuresFinalNewline: ensuresFinalNewline
        )
        guard let data = prepared.data(using: encoding.foundationEncoding) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        return FileWrapper(regularFileWithContents: data)
    }

    static func decode(_ data: Data) throws -> (text: String, encoding: QeditorTextEncoding) {
        for candidate in QeditorTextEncoding.detectionOrder {
            if let text = String(data: data, encoding: candidate.foundationEncoding) {
                return (text, candidate)
            }
        }
        throw CocoaError(.fileReadInapplicableStringEncoding)
    }

    static func prepareForSave(
        _ text: String,
        lineEnding: QeditorLineEnding,
        trimsTrailingWhitespace: Bool,
        ensuresFinalNewline: Bool
    ) -> String {
        var lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        if trimsTrailingWhitespace {
            lines = lines.map { $0.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression) }
        }

        var result = lines.joined(separator: lineEnding.sequence)
        if ensuresFinalNewline, !result.isEmpty, !result.hasSuffix(lineEnding.sequence) {
            result += lineEnding.sequence
        }
        return result
    }
}
