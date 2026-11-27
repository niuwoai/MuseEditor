import Darwin
import Foundation
import MachO

nonisolated enum PerformanceStackCapture {
    static let durationSeconds: Int = 2
    private static let symbolicationGraceSeconds: TimeInterval = 30
    private static let pollInterval: Duration = .milliseconds(20)
    private static let readBlockBytes = 64 * 1024
    private static let maxRawBytes = 8 * 1024 * 1024

    @concurrent
    static func capture() async throws -> String? {
        try Task.checkCancellation()
        guard let executable = Bundle.main.executableURL else { return nil }
        let applicationImages = loadedApplicationImages(executable: executable)
        let stdout = Pipe()
        let reader = stdout.fileHandleForReading
        let writer = stdout.fileHandleForWriting
        defer { reader.closeFile() }
        let descriptor = reader.fileDescriptor
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) != -1 else {
            throw CaptureError.configureOutput(errno)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = [String(getpid()), String(durationSeconds), "-mayDie", "-file", "/dev/stdout"]
        process.environment = ["LC_ALL": "C"]
        process.standardOutput = writer
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning {
                _ = Darwin.kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
        }
        // FileHandle redirection leaves the parent's descriptor open. Close it for EOF detection.
        writer.closeFile()

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(Double(durationSeconds) + symbolicationGraceSeconds))
        var output = Data()
        var block = [UInt8](repeating: 0, count: readBlockBytes)
        var reachedEOF = false
        while true {
            try Task.checkCancellation()
            guard clock.now < deadline else { throw CaptureError.timeout }
            if !reachedEOF {
                let count = block.withUnsafeMutableBytes { bytes in
                    Darwin.read(descriptor, bytes.baseAddress, min(bytes.count, maxRawBytes - output.count + 1))
                }
                if count > 0 {
                    guard count <= maxRawBytes - output.count else { throw CaptureError.outputLimit }
                    output.append(contentsOf: block.prefix(count))
                    continue
                }
                if count == 0 {
                    reachedEOF = true
                } else {
                    let error = errno
                    if error == EINTR { continue }
                    guard error == EAGAIN || error == EWOULDBLOCK else { throw CaptureError.readOutput(error) }
                }
            }
            if reachedEOF && !process.isRunning { break }
            try await Task.sleep(for: pollInterval)
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw CaptureError.sampleFailed(process.terminationStatus)
        }
        try Task.checkCancellation()
        guard let raw = String(data: output, encoding: .utf8) else { return nil }
        let result = PerformanceStackRedactor.redact(raw, executableURL: executable, applicationImages: applicationImages)
        try Task.checkCancellation()
        return result
    }

    private static func loadedApplicationImages(executable: URL) -> [UInt64: String] {
        var images: [UInt64: String] = [:]
        if let header = _dyld_get_image_header(0) {
            images[UInt64(UInt(bitPattern: header))] = executable.lastPathComponent
        }
        #if DEBUG
        let debugImage = executable.appendingPathExtension("debug.dylib").resolvingSymlinksInPath()
        for index in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(index), let path = String(validatingCString: name),
                  path.hasSuffix("/" + debugImage.lastPathComponent),
                  URL(fileURLWithPath: path).resolvingSymlinksInPath().path == debugImage.path,
                  let header = _dyld_get_image_header(index) else { continue }
            images[UInt64(UInt(bitPattern: header))] = debugImage.lastPathComponent
            break
        }
        #endif
        return images
    }

    enum CaptureError: Error {
        case configureOutput(Int32)
        case readOutput(Int32)
        case timeout
        case outputLimit
        case sampleFailed(Int32)
    }
}

nonisolated enum PerformanceStackRedactor {
    private static let maxReportBytes = 1024 * 1024
    private static let maxLineBytes = 8 * 1024
    private static let maxThreadHeaderBytes = 128
    private static let graphHeader = "Call graph:"
    private static let imagesHeader = "Binary Images:"
    private static let truncationNotice = "\n[Call graph truncated to fit report size limit]\n"
    private static let systemImageRoots = ["/System/Library/", "/usr/lib/",
                                           "/System/Cryptexes/OS/System/Library/", "/System/Cryptexes/OS/usr/lib/"]
    private static let imagePattern = regex(#"^[ \t]*(0x[0-9a-fA-F]{1,16})[ \t]+-[ \t]+(0x[0-9a-fA-F]{1,16})[ \t]+\+?([A-Za-z0-9._+-]+)[ \t]+[^<>]*<([0-9a-fA-F-]{36})>[ \t]+(.+)$"#)
    private static let imageNamePattern = regex(#"^[A-Za-z0-9._+-]+$"#)
    private static let threadPattern = regex(#"^([\t +!|:\-]*[0-9]+[ \t]+Thread_[0-9]+)(?=[ \t:]|$)"#)
    // Source positions may occur before or after the instruction address. Match the bracketed
    // address after the image annotation and optional offset/source, without retaining either suffix.
    private static let framePattern = regex(#"^([\t +!|:\-]*[0-9]+[ \t]+)(.+?)[ \t]+\(in [^)]+\)(?:[ \t]+load address 0x[0-9a-fA-F]{1,16})?(?:[ \t]+\+[ \t]+(?:[0-9]+|0x[0-9a-fA-F]{1,16}))?(?:[ \t]+\([^)]*\))?[ \t]+\[(0x[0-9a-fA-F]{1,16})\](?:[ \t]+.*)?$"#)
    private static let addressOnlyPattern = regex(#"^([\t +!|:\-]*[0-9]+[ \t]+)(?:\?\?\?[ \t]+)?\[(0x[0-9a-fA-F]{1,16})\](?:[ \t]+.*)?$"#)
    private static let printableSymbolPattern = regex(#"^[ -~]+$"#)

    static func redact(
        _ text: String,
        executableURL: URL? = nil,
        applicationImages: [UInt64: String] = [:],
        reportByteLimit: Int = maxReportBytes
    ) -> String? {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let graphIndex = lines.firstIndex(of: Substring(graphHeader)),
              let imagesIndex = lines.firstIndex(of: Substring(imagesHeader)), graphIndex < imagesIndex else { return nil }
        let executablePath = executableURL?.resolvingSymlinksInPath().path
        let images = lines[(imagesIndex + 1)...].compactMap { line -> Image? in
            guard line.utf8.count <= maxLineBytes, let row = fields(in: String(line), matching: imagePattern),
                  let start = parseAddress(row[0]), let end = parseAddress(row[1]), start <= end,
                  let uuid = UUID(uuidString: row[3]) else { return nil }
            let path = row[4]
            let name: String?
            if let loadedName = applicationImages[start] {
                name = loadedName
            } else if path == executablePath {
                name = executableURL?.lastPathComponent
            } else if isSystemImagePath(path) {
                name = row[2]
            } else {
                name = nil
            }
            let safeName = name.flatMap { fields(in: $0, matching: imageNamePattern) == nil ? nil : $0 }
            return Image(start: start, end: end, name: safeName, uuid: uuid)
        }.sorted { $0.start < $1.start }
        let imageRanges = nonoverlappingImages(images)
        var threads: [SampleThread] = []
        for line in lines[(graphIndex + 1)..<imagesIndex] {
            if line.hasPrefix("Total number in stack") || line.hasPrefix("Sort by top of stack") { break }
            let isLongLine = line.utf8.count > maxLineBytes
            let text = isLongLine ? String(decoding: line.utf8.prefix(maxThreadHeaderBytes), as: UTF8.self) : String(line)
            if let thread = fields(in: text, matching: threadPattern) {
                threads.append(SampleThread(header: thread[0] + "\n"))
                continue
            }
            guard !isLongLine, !threads.isEmpty else { continue }
            if let frame = fields(in: text, matching: framePattern) {
                threads[threads.count - 1].append(renderFrame(prefix: frame[0], symbol: frame[1],
                                                               address: frame[2], images: imageRanges))
            } else if let frame = fields(in: text, matching: addressOnlyPattern) {
                threads[threads.count - 1].append(renderFrame(prefix: frame[0], symbol: nil,
                                                               address: frame[1], images: imageRanges))
            }
        }
        guard threads.contains(where: { !$0.frames.isEmpty }) else { return nil }
        let prefix = graphHeader + "\n"
        let imageLines = imageRanges.compactMap(\.rendered).joined()
        let suffix = "\n" + imagesHeader + "\n" + imageLines
        let budget = min(maxReportBytes, reportByteLimit)
        guard budget >= prefix.utf8.count + suffix.utf8.count,
              let graph = renderGraph(threads, budget: budget - prefix.utf8.count - suffix.utf8.count) else { return nil }
        return prefix + graph + suffix
    }

    private static func renderFrame(prefix: String, symbol: String?, address: String, images: [Image]) -> String {
        guard let value = parseAddress(address), let name = image(at: value, in: images)?.name else {
            return "\(prefix)???\n"
        }
        var safeSymbol = "???"
        if let symbol, !symbol.contains("/"), !symbol.contains("\\"), !symbol.contains(" (in "),
           fields(in: symbol, matching: printableSymbolPattern) != nil {
            safeSymbol = symbol
        }
        return "\(prefix)\(safeSymbol)  (in \(name))  [\(address)]\n"
    }

    private static func renderGraph(_ threads: [SampleThread], budget: Int) -> String? {
        let minimum = threads.reduce(0) { $0 + $1.minimumBytes }
        let total = threads.reduce(minimum) { $0 + $1.extraBytes }
        let truncated = total > budget
        var counts = threads.map { $0.frames.count }
        if truncated {
            // Reserve every header and first frame. Shorter threads can return unused budget before
            // allocating to longer ones. Each thread keeps a contiguous prefix of parsed frames.
            var remaining = budget - truncationNotice.utf8.count - minimum
            guard remaining >= 0 else { return nil }
            let indices = threads.indices.sorted { threads[$0].extraBytes < threads[$1].extraBytes }
            for (position, index) in indices.enumerated() {
                let frames = threads[index].frames
                var allowance = remaining / (indices.count - position)
                counts[index] = min(1, frames.count)
                for frame in frames.dropFirst() {
                    guard frame.bytes <= allowance else { break }
                    counts[index] += 1
                    allowance -= frame.bytes
                    remaining -= frame.bytes
                }
            }
        }
        var graph = ""
        graph.reserveCapacity(min(total, budget))
        for (thread, count) in zip(threads, counts) {
            graph += thread.header
            for frame in thread.frames.prefix(count) { graph += frame.text }
        }
        if truncated { graph += truncationNotice }
        return graph
    }

    private struct SampleThread {
        let header: String
        var frames: [(text: String, bytes: Int)] = []
        var extraBytes = 0

        var minimumBytes: Int { header.utf8.count + (frames.first?.bytes ?? 0) }

        mutating func append(_ text: String) {
            let bytes = text.utf8.count
            if !frames.isEmpty { extraBytes += bytes }
            frames.append((text, bytes))
        }
    }

    private static func isSystemImagePath(_ path: String) -> Bool {
        guard systemImageRoots.contains(where: { path.hasPrefix($0) }), !path.contains("\\") else { return false }
        return !path.split(separator: "/").contains { $0 == "." || $0 == ".." }
    }

    // Reject overlapping rows instead of attributing a private frame to an ambiguous trusted range.
    private static func nonoverlappingImages(_ sorted: [Image]) -> [Image] {
        var highestPreviousEnd: UInt64?
        return sorted.enumerated().compactMap { index, image in
            let overlapsPrevious = highestPreviousEnd.map { image.start <= $0 } ?? false
            highestPreviousEnd = max(highestPreviousEnd ?? 0, image.end)
            let overlapsNext = index + 1 < sorted.count && sorted[index + 1].start <= image.end
            return overlapsPrevious || overlapsNext ? nil : image
        }
    }

    private static func image(at address: UInt64, in images: [Image]) -> Image? {
        var lower = 0
        var upper = images.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if images[middle].start <= address { lower = middle + 1 } else { upper = middle }
        }
        guard lower > 0, address <= images[lower - 1].end else { return nil }
        return images[lower - 1]
    }

    private struct Image {
        let start: UInt64
        let end: UInt64
        let name: String?
        let uuid: UUID

        var rendered: String? {
            guard let name else { return nil }
            return "       0x\(String(start, radix: 16)) - 0x\(String(end, radix: 16))  \(name) <\(uuid.uuidString)>\n"
        }
    }

    private static func parseAddress(_ value: String) -> UInt64? {
        UInt64(value.dropFirst(2), radix: 16)
    }

    private static func fields(in text: String, matching pattern: NSRegularExpression) -> [String]? {
        guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Programmer-authored regular expressions only.
        try! NSRegularExpression(pattern: pattern)
    }
}
