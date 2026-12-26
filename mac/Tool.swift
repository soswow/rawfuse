import Foundation

/// Runs the programs the app is a front for, as child processes: a fuse can be stopped
/// at any time and returns its memory.
final class Tool: @unchecked Sendable {  // Process is safe to terminate from any thread
    private let process = Process()

    /// Starts `program` and returns its exit status. `line` gets each line it prints.
    func run(_ program: URL, _ arguments: [String], in directory: URL? = nil, line: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        let pipe = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        // An app started from the Finder does not get the shell's PATH.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment
        let ended = AsyncStream<Void> { stream in process.terminationHandler = { _ in stream.finish() } }
        try process.run()
        for try await text in pipe.fileHandleForReading.bytes.lines { line(text) }
        for await _ in ended {}
        return process.terminationStatus
    }

    /// rawfuse stops at its next step and removes its unfinished files.
    func stop() { if process.isRunning { process.terminate() } }

    static var rawfuse: URL {
        if let path = ProcessInfo.processInfo.environment["RAWFUSE_TOOL"] { return URL(filePath: path) }
        return Bundle.main.bundleURL.appending(path: "Contents/Helpers/rawfuse")
    }

    static var colorChecker: URL? { Bundle.main.url(forResource: "colorchecker", withExtension: "py") }

    /// Python with the modules the colour check needs.
    static var python: URL? {
        [ProcessInfo.processInfo.environment["RAWFUSE_PYTHON"], "/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
            .compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(filePath: $0) }
    }
}

/// Repeats the fuse that made an image and returns how one pixel got its value.
struct Explanation {
    let trace: Trace
    let report: Report
    let matchesImage: Bool

    /// The recorded command without its outputs, writing to `output` instead.
    static func arguments(repeating command: [String], row: Int, col: Int, output: URL) -> [String] {
        var result = ["-o", output.path, "--force", "-q", "--explain", "\(row),\(col)"]
        var skip = false
        for word in command {
            if skip { skip = false; continue }
            switch word {
            case "-o", "--output", "--report", "--write-cfa", "--explain": skip = true
            case "--force": break
            default: result.append(word)
            }
        }
        return result
    }

    static func run(_ image: LoadedImage, row: Int, col: Int, scratch: URL, tool: Tool = Tool()) async throws -> Explanation {
        guard let command = image.report?.command else {
            throw Failure("This image’s report does not record how it was made. Fuse it again with this version.")
        }
        let output = scratch.appending(path: "explain.exr"), log = Lines()
        let folder = image.report?.workingDirectory.map { URL(filePath: $0) }
        let status = try await tool.run(Tool.rawfuse, arguments(repeating: command, row: row, col: col, output: output), in: folder) { log.add($0) }
        defer { try? FileManager.default.removeItem(at: output) }
        guard status == 0 else { throw Failure("Repeating the fuse failed: \(log.all.last ?? "no message")") }
        let report = try Report.decode(Data(contentsOf: output.deletingPathExtension().appendingPathExtension("json")))
        guard let trace = report.explain?.first else { throw Failure("rawfuse returned no explanation.") }
        let shown = image.rgb(row: row, col: col)
        let same = (0..<3).allSatisfy { abs(trace.outputRgb[$0] - Double(shown[$0])) <= 1e-5 * max(1e-6, abs(trace.outputRgb[$0])) }
        return Explanation(trace: trace, report: report, matchesImage: same)
    }
}

/// Lines collected from another thread.
final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
}
