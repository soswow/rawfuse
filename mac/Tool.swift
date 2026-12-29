import Foundation

/// Runs the programs the app is a front for, as child processes: a fuse can be stopped
/// at any time and returns its memory.
final class Tool: @unchecked Sendable {  // Process is safe to terminate from any thread
    private let process = Process()
    private let lock = NSLock()
    private var stopped = false

    /// Starts `program` and returns its exit status, not 0 when it was stopped before.
    /// `line` gets each line it prints.
    func run(_ program: URL, _ arguments: [String], in directory: URL? = nil, quality: QualityOfService = .userInitiated, line: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        let pipe = Pipe()
        process.qualityOfService = quality
        process.executableURL = program
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        // An app started from the Finder does not get the shell's PATH.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        // A released app carries the camera data. Data installed on this Mac comes first.
        if let data = Bundle.main.url(forResource: "rawtoaces", withExtension: nil) {
            let installed = environment["RAWTOACES_DATA_PATH"] ?? "/usr/local/share/rawtoaces/data:/opt/homebrew/share/rawtoaces/data"
            environment["RAWTOACES_DATA_PATH"] = installed + ":" + data.path(percentEncoded: false)
        }
        process.environment = environment
        let ended = AsyncStream<Void> { stream in process.terminationHandler = { _ in stream.finish() } }
        guard try lock.withLock({ if !stopped { try process.run() }; return !stopped }) else { return SIGTERM }
        for try await text in pipe.fileHandleForReading.bytes.lines { line(text) }
        for await _ in ended {}
        return process.terminationStatus
    }

    /// rawfuse stops at its next step and removes its unfinished files.
    func stop() {
        lock.withLock {
            stopped = true
            if process.isRunning { process.terminate() }
        }
    }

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

/// Lets one fuse run at a time, in the order they were started: each keeps every processor
/// core busy and takes about 2 GB.
@MainActor final class Turns {
    static let shared = Turns()
    private(set) var busy = false
    private var waiting: [(tool: Tool, start: CheckedContinuation<Bool, Never>)] = []

    /// Runs `work` when it is this tool's turn. Returns nil if it left the queue before.
    func run<T>(_ tool: Tool, _ work: () async throws -> T) async rethrows -> T? {
        if busy { guard await withCheckedContinuation({ waiting.append((tool, $0)) }) else { return nil } }
        busy = true
        defer { if waiting.isEmpty { busy = false } else { waiting.removeFirst().start.resume(returning: true) } }
        return try await work()
    }

    func leave(_ tool: Tool) {
        if let index = waiting.firstIndex(where: { $0.tool === tool }) { waiting.remove(at: index).start.resume(returning: false) }
    }
}

/// Repeats the fuse that made an image and returns how one pixel got its value.
struct Explanation {
    let trace: Trace
    let report: Report
    let matchesImage: Bool

    /// The recorded command without its outputs, writing to `output` instead. Images of
    /// versions that did not turn them stay in sensor order. `brackets` takes the place of the
    /// project, which may have other brackets by now.
    static func arguments(repeating command: [String], row: Int, col: Int, output: URL, brackets: URL? = nil, isTurned: Bool = true) -> [String] {
        var result = ["-o", output.path, "--force", "-q", "--explain", "\(row),\(col)"] + (isTurned ? [] : ["--orientation", "sensor"]) + (brackets.map { ["--groups", $0.path] } ?? [])
        var skip = false
        for (index, word) in command.enumerated() {
            if skip { skip = false; continue }
            switch word {
            case "--": return result + command[index...]  // All remaining words are file names.
            case "-o", "--output", "--report", "--write-cfa", "--explain": skip = true
            case "--groups" where brackets != nil: skip = true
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
        var brackets: URL?
        if let data = try image.report?.bracketsFile() {
            brackets = scratch.appending(path: "explain.groups.json")
            try data.write(to: brackets!, options: .atomic)
        }
        let folder = image.report?.workingDirectory.map { URL(filePath: $0) }
        let status = try await tool.run(Tool.rawfuse, arguments(repeating: command, row: row, col: col, output: output, brackets: brackets, isTurned: image.report?.orientation != nil), in: folder) { log.add($0) }
        defer { try? FileManager.default.removeItem(at: output) }
        guard status == 0 else { throw Failure("Repeating the fuse failed: \(log.all.last ?? "no message")") }
        let report = try Report.decode(Data(contentsOf: output.deletingPathExtension().appendingPathExtension("json")))
        guard let trace = report.explain?.first else { throw Failure("rawfuse returned no explanation.") }
        let shown = image.rgb(row: row, col: col)
        let isHalf = image.report?.pixelType == "half"  // Rounded to 11 bits, or to steps of 2^-24
        let same = (0..<3).allSatisfy {
            let value = trace.outputRgb[$0], rounding = isHalf ? max(0x1p-11 * abs(value), 0x1p-25) : 0
            return abs(value - Double(shown[$0])) <= rounding + 1e-5 * max(1e-6, abs(value))
        }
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
