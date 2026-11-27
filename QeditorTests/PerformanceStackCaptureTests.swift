import Foundation
import XCTest
@testable import Qeditor

final class PerformanceStackCaptureTests: XCTestCase {
    func testRedactionTrustsOnlyVerifiedImagesAndKeepsSymbolicationData() throws {
        let sample = """
        Process: synthetic-private-process
        Path: /Users/fixtures-only/Qeditor
        Call graph:
            86 Thread_45106520   DispatchQueue_1: fixtures-only-queue
            + 86 redraw()  (in Qeditor) + 18 (Editor.swift:20)  [0x1018]
            + 86 layout()  (in Qeditor) + 32  [0x1020]  /Users/fixtures-only/[0x3030]/Editor.swift:29
            + 86 [0x1030]
            + 86 ???  (in ???)  load address 0x1000 + 0x40  [0x1040]
            + 86 runLoop  (in Foundation) + 8  [0x2020]
            + 86 private_symbol  (in private_addon) + 8  [0x3030]
            + 86 counterfeit_symbol  (in Qeditor) + 8  [0x4030]
            + 86 escaped_symbol  (in private_addon) + 8  [0x5030]
            + 86 /Users/fixtures-only/unsafe  (in Foundation) + 8  [0x2020]

        Total number in stack (recursive counted multiple, when >=5):
            99 Thread_99
            + 99 unexpected_summary_symbol  (in Qeditor) + 18  [0x1018]

        Binary Images:
            0x1000 - 0x10ff +Qeditor (1.0) <84EDE66A-D6E7-36ED-A512-3FDBDE7D9265> /Users/fixtures-only/Qeditor
            0x2000 - 0x20ff com.apple.Foundation (1.0) <49A46327-F2D0-48E0-B936-6C698352E536> /System/Library/Frameworks/Foundation.framework/Foundation
            0x3000 - 0x30ff private_addon (1.0) <F2BCEB9A-0FEC-3C92-B6EA-8E37157050E8> /Users/fixtures-only/private_addon
            0x4000 - 0x40ff +Qeditor (1.0) <F2BCEB9A-0FEC-3C92-B6EA-8E37157050E8> /tmp/*/Qeditor
            0x5000 - 0x50ff private_addon (1.0) <F2BCEB9A-0FEC-3C92-B6EA-8E37157050E8> /usr/lib/../../tmp/private_addon
        """
        let clean = try XCTUnwrap(PerformanceStackRedactor.redact(
            sample, executableURL: URL(fileURLWithPath: "/Users/fixtures-only/Qeditor")
        ))
        for kept in ["Call graph:", "Thread_45106520\n", "redraw()  (in Qeditor)  [0x1018]",
                     "layout()  (in Qeditor)  [0x1020]", "???  (in Qeditor)  [0x1030]",
                     "???  (in Qeditor)  [0x1040]", "runLoop  (in com.apple.Foundation)  [0x2020]", "???  (in com.apple.Foundation)  [0x2020]",
                     "0x1000 - 0x10ff  Qeditor <84EDE66A-D6E7-36ED-A512-3FDBDE7D9265>"] {
            XCTAssertTrue(clean.contains(kept), kept)
        }
        for removed in ["fixtures-only", "DispatchQueue", "Editor.swift", "private_symbol", "private_addon",
                        "counterfeit_symbol", "escaped_symbol", "unexpected_summary_symbol", "Thread_99",
                        "/System/Library/", "/usr/lib/", "0x3030", "F2BCEB9A-0FEC-3C92-B6EA-8E37157050E8"] {
            XCTAssertFalse(clean.contains(removed), removed)
        }
    }

    func testMatchesMaskedImageByDyldAddressWithoutTrustingMatchingNames() throws {
        let sample = """
        Call graph:
            1 Thread_1
            + 1 highlight()  (in Qeditor.debug.dylib) + 32  [0x1010]
            + 1 counterfeit()  (in Qeditor.debug.dylib) + 32  [0x2010]
        Binary Images:
            0x1000 - 0x10ff +Qeditor.debug.dylib (1.0) <84EDE66A-D6E7-36ED-A512-3FDBDE7D9265> /tmp/*/Qeditor.debug.dylib
            0x2000 - 0x20ff +Qeditor.debug.dylib (1.0) <49A46327-F2D0-48E0-B936-6C698352E536> /tmp/*/Qeditor.debug.dylib
        """
        let clean = try XCTUnwrap(PerformanceStackRedactor.redact(sample, applicationImages: [0x1000: "Qeditor.debug.dylib"]))
        XCTAssertTrue(clean.contains("highlight()  (in Qeditor.debug.dylib)  [0x1010]"))
        XCTAssertTrue(clean.contains("84EDE66A-D6E7-36ED-A512-3FDBDE7D9265"))
        XCTAssertFalse(clean.contains("counterfeit"))
        XCTAssertFalse(clean.contains("49A46327-F2D0-48E0-B936-6C698352E536"))
    }

    func testAmbiguousRangesDoNotRevealSymbolsOrImageIdentifiers() throws {
        let sample = """
        Call graph:
            1 Thread_1
            + 1 private_symbol  (in private_addon) + 32  [0x1088]
        Binary Images:
            0x1000 - 0x10ff dyld (1.0) <84EDE66A-D6E7-36ED-A512-3FDBDE7D9265> /usr/lib/dyld
            0x1080 - 0x1100 private_addon (1.0) <49A46327-F2D0-48E0-B936-6C698352E536> /tmp/private_addon
        """
        let clean = try XCTUnwrap(PerformanceStackRedactor.redact(sample))
        XCTAssertTrue(clean.contains("+ 1 ???\n"))
        XCTAssertFalse(clean.contains("private_symbol"))
        XCTAssertFalse(clean.contains("dyld"))
        XCTAssertFalse(clean.contains("0x1088"))
    }

    func testByteBudgetPreservesLaterThreadsAndContiguousPrefixes() throws {
        let budget = 550
        let longFirstThread = (1...60).map { "    + 1 frame\($0)  (in dyld) + 8  [0x1010]\n" }.joined()
        let longQueueLabel = String(repeating: "fixtures-only-queue", count: 512)
        let sample = """
        Call graph:
            1 Thread_1
        \(longFirstThread)    1 Thread_2  DispatchQueue_2: \(longQueueLabel)
            + 1 workerMain  (in dyld) + 8  [0x1020]
            + 1 workerLeaf  (in dyld) + 8  [0x1030]
            1 Thread_3
            + 1 lastWorker  (in dyld) + 8  [0x1040]
        Binary Images:
            0x1000 - 0x10ff dyld (1.0) <D8104ED6-185E-3A2F-AD71-B91EDDBE2598> /usr/lib/dyld
        """
        let complete = try XCTUnwrap(PerformanceStackRedactor.redact(sample))
        XCTAssertTrue(complete.contains("frame60  (in dyld)"))
        XCTAssertFalse(complete.contains("Call graph truncated"))
        let clean = try XCTUnwrap(PerformanceStackRedactor.redact(sample, reportByteLimit: budget))
        XCTAssertLessThanOrEqual(clean.utf8.count, budget)
        for kept in ["Thread_1\n", "Thread_2\n", "Thread_3\n", "frame1  (in dyld)", "workerMain", "workerLeaf",
                     "lastWorker", "Call graph truncated", "D8104ED6-185E-3A2F-AD71-B91EDDBE2598"] {
            XCTAssertTrue(clean.contains(kept), kept)
        }
        let firstThreadFrameNumbers = clean.split(separator: "\n").compactMap { line -> Int? in
            guard let start = line.range(of: "frame")?.upperBound else { return nil }
            return Int(line[start...].prefix(while: \.isNumber))
        }
        XCTAssertGreaterThan(firstThreadFrameNumbers.count, 1)
        XCTAssertLessThan(firstThreadFrameNumbers.count, 60)
        XCTAssertEqual(firstThreadFrameNumbers, Array((1...60).prefix(firstThreadFrameNumbers.count)))
        XCTAssertFalse(clean.contains("fixtures-only-queue"))
        XCTAssertNil(PerformanceStackRedactor.redact(sample, reportByteLimit: 120))
    }

    func testRejectsMissingSectionsAndEmptyThreads() {
        XCTAssertNil(PerformanceStackRedactor.redact("Process: fixtures-only-process"))
        XCTAssertNil(PerformanceStackRedactor.redact("Call graph:\n    1 Thread_1\nBinary Images:\n"))
        XCTAssertNil(PerformanceStackRedactor.redact("Binary Images:\nCall graph:\n    1 Thread_1\n"))
    }
}
