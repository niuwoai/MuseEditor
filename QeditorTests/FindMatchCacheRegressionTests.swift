import Foundation
import Testing
@testable import Qeditor

@MainActor
struct FindMatchCacheRegressionTests {
    @Test("repeated reads and query changes retain case insensitive UTF16 ranges")
    func repeatedReadsAndQueryChanges() {
        let state = AppState(fileContent: "😀 Cat cat dog", editorSettings: .default)
        state.findQuery = "cat"
        let expected = [NSRange(location: 3, length: 3), NSRange(location: 7, length: 3)]
        #expect(state.findMatchRanges == expected)
        #expect(state.findMatchRanges == expected)
        state.findQuery = "dog"
        #expect(state.findMatchRanges == [NSRange(location: 11, length: 3)])
        state.findQuery = ""
        #expect(state.findMatchRanges.isEmpty)
        state.findQuery = "cat"
        #expect(state.findMatchRanges == expected)
    }

    @Test("equal length assignments invalidate even without an active tab")
    func equalLengthReplacementWithoutTab() {
        let state = AppState(fileContent: "one x", editorSettings: .default)
        state.findQuery = "one"
        #expect(state.activeTabID == nil)
        #expect(state.findMatchRanges == [NSRange(location: 0, length: 3)])
        state.fileContent = "x one"
        #expect(state.findMatchRanges == [NSRange(location: 2, length: 3)])
        state.fileContent = "other"
        #expect(state.findMatchRanges.isEmpty)
        state.fileContent = "one x"
        #expect(state.findMatchRanges == [NSRange(location: 0, length: 3)])
    }

    @Test("canonically equal content with different UTF16 storage invalidates offsets")
    func canonicalEquivalenceDoesNotRetainStaleRanges() {
        let state = AppState(fileContent: "é hit", editorSettings: .default)
        state.findQuery = "hit"
        #expect(state.findMatchRanges == [NSRange(location: 2, length: 3)])
        let decomposed = "e\u{301} hit"
        #expect(state.fileContent == decomposed)
        state.fileContent = decomposed
        #expect(state.findMatchRanges == [NSRange(location: 3, length: 3)])
    }

    @Test("mutating content and clearing it invalidate a cached empty result")
    func inPlaceMutationAndEmptyResults() {
        let state = AppState(fileContent: "abc", editorSettings: .default)
        state.findQuery = "hit"
        #expect(state.findMatchRanges.isEmpty)
        state.fileContent.append(" hit")
        #expect(state.findMatchRanges == [NSRange(location: 4, length: 3)])
        state.fileContent.removeAll()
        #expect(state.findMatchRanges.isEmpty)
        state.findQuery = ""
        state.fileContent = "hit"
        #expect(state.findMatchRanges.isEmpty)
        state.findQuery = "hit"
        #expect(state.findMatchRanges == [NSRange(location: 0, length: 3)])
    }

    @Test("replacement commands rebuild matches after changing the source")
    func replaceCommandsInvalidateMatches() {
        let state = AppState(fileContent: "cat cat", editorSettings: .default)
        state.findQuery = "cat"
        state.replaceText = "dog"
        #expect(state.findMatchRanges.count == 2)
        #expect(state.replaceCurrentFindMatch())
        #expect(state.fileContent == "dog cat")
        #expect(state.findMatchRanges == [NSRange(location: 4, length: 3)])
        #expect(state.replaceAllFindMatches() == 1)
        #expect(state.fileContent == "dog dog")
        #expect(state.findMatchRanges.isEmpty)
    }

    @Test("tab activation invalidates cached ranges through snapshot application")
    func tabActivationRefreshesMatches() {
        let first = EditorTab(url: URL(fileURLWithPath: "/tmp/qeditor-find-cache-a.txt"), content: "one x")
        let second = EditorTab(url: URL(fileURLWithPath: "/tmp/qeditor-find-cache-b.txt"), content: "x one")
        let state = AppState(fileContent: "one x", editorSettings: .default)
        state.tabs = [first, second]
        state.activeTabID = first.id
        state.findQuery = "one"
        #expect(state.findMatchRanges == [NSRange(location: 0, length: 3)])
        #expect(state.activateTab(id: second.id))
        #expect(state.findMatchRanges == [NSRange(location: 2, length: 3)])
        #expect(state.activateTab(id: first.id))
        #expect(state.findMatchRanges == [NSRange(location: 0, length: 3)])
    }
}
