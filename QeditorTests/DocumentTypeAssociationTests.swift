//
//  DocumentTypeAssociationTests.swift
//  QeditorTests
//
//  Keeps Finder's explicit Qeditor file associations aligned with the text
//  formats that the editor can safely open and syntax-highlight.
//

import Foundation
import Testing

@Suite
struct DocumentTypeAssociationTests {
    private let extendedTextIdentifier = "im.some.qeditor.extended-text"

    private let expectedExtensions: Set<String> = [
        "md", "mdx", "yaml", "yml", "toml", "env", "conf", "ini",
        "jsonc", "jsonl", "graphql", "proto", "tf", "hcl", "vue",
        "svelte", "astro", "diff", "patch",
    ]

    private func appInfoPlist() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Qeditor/Info.plist")
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        )
        return try #require(plist as? [String: Any])
    }

    @Test("Finder offers Qeditor for the extended text document type")
    func extendedTextTypeIsRegisteredForEditing() throws {
        let info = try appInfoPlist()
        let documentTypes = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
        let editableType = try #require(documentTypes.first { documentType in
            guard documentType["CFBundleTypeRole"] as? String == "Editor",
                  documentType["LSHandlerRank"] as? String == "Alternate",
                  let contentTypes = documentType["LSItemContentTypes"] as? [String] else {
                return false
            }
            return contentTypes.contains(extendedTextIdentifier)
        })

        #expect(editableType["LSHandlerRank"] as? String == "Alternate")
    }

    @Test("all selected text extensions belong to the imported text type")
    func selectedExtensionsAreDeclaredAsText() throws {
        let info = try appInfoPlist()
        let declarations = try #require(info["UTImportedTypeDeclarations"] as? [[String: Any]])
        let declaration = try #require(declarations.first {
            $0["UTTypeIdentifier"] as? String == extendedTextIdentifier
        })
        let conformances = try #require(declaration["UTTypeConformsTo"] as? [String])
        let tags = try #require(declaration["UTTypeTagSpecification"] as? [String: Any])
        let extensions = try #require(tags["public.filename-extension"] as? [String])

        #expect(conformances.contains("public.text"))
        #expect(Set(extensions) == expectedExtensions)
    }
}
