import Foundation
import Testing
@testable import Qeditor

struct QeditorDocumentTests {
    @Test("new documents use plain text while existing source files remain readable")
    func documentContentTypes() {
        #expect(QeditorDocument.writableContentTypes == [.plainText])
        #expect(QeditorDocument.readableContentTypes.contains(.sourceCode))
    }

    @Test("save normalization keeps the selected line ending")
    func saveNormalization() {
        let result = QeditorDocument.prepareForSave(
            "one  \r\ntwo\t",
            lineEnding: .crlf,
            trimsTrailingWhitespace: true,
            ensuresFinalNewline: true
        )
        #expect(result == "one\r\ntwo\r\n")
    }

    @Test("line ending detection distinguishes LF and CRLF")
    func lineEndingDetection() {
        #expect(QeditorLineEnding.detect(in: "one\ntwo") == .lf)
        #expect(QeditorLineEnding.detect(in: "one\r\ntwo") == .crlf)
    }

    @Test("UTF-8 decoding stays the default detection path")
    func utf8Decoding() throws {
        let decoded = try QeditorDocument.decode(Data("你好 Qeditor".utf8))
        #expect(decoded.text == "你好 Qeditor")
        #expect(decoded.encoding == .utf8)
    }
}
