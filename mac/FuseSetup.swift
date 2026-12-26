import Foundation

/// What a mask tells the fuse about a bracket. Raw values are the manifest's keys.
enum MaskRole: String, CaseIterable, Identifiable {
    case valid = "valid_mask", contribution = "contribution_mask", calibration = "calibration_mask", drift = "drift_mask"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .valid: "Usable area"
        case .contribution: "Area to replace"
        case .calibration: "Area for measuring the filter"
        case .drift: "Unfiltered area"
        }
    }
}

struct Bracket: Identifiable, Equatable {
    enum Filter: String, CaseIterable { case none, measured, known }
    let id = UUID()
    var name: String
    var photos: [URL] = []
    var filter = Filter.none
    var stops = ""  // One number, or R,G,B
    var masks: [MaskRole: URL] = [:]
}

enum Align: String, CaseIterable { case off, apply, report }
enum White: String, CaseIterable { case median, reference, frame, illuminant, custom }
enum MatrixChoice: String, CaseIterable { case auto, spectral, metadata, adobe }
enum Brightness: String, CaseIterable { case geomean, luminance, none }
enum Demosaic: String, CaseIterable { case bilinear, mhc, splat }

/// Everything the Fuse panel sets, and the rawfuse command it stands for.
struct FuseSetup: Equatable {
    var brackets = [Bracket(name: "main")]
    var output: URL?
    var outputChosen = false      // By the user, so adding photos no longer moves it
    var align = Align.off
    var space = "aces"
    var white = White.median
    var whiteText = ""
    var matrix = MatrixChoice.auto
    var brightness = Brightness.geomean
    var luminanceConstant = "", fNumber = ""
    var demosaic = Demosaic.bilinear
    var aux = true
    var other = ""

    static let rawExtensions: Set<String> = ["dng", "cr2", "cr3", "nef", "nrw", "arw", "raf", "orf", "rw2", "pef", "srw", "3fr", "iiq", "raw"]
    static func isRaw(_ url: URL) -> Bool { rawExtensions.contains(url.pathExtension.lowercased()) }

    var photoCount: Int { brackets.reduce(0) { $0 + $1.photos.count } }

    /// Why this cannot be fused yet.
    var problem: String? {
        if photoCount == 0 { return "Add photos first." }
        if let empty = brackets.first(where: \.photos.isEmpty) { return "“\(empty.name)” has no photos." }
        if Set(brackets.map(\.name)).count < brackets.count { return "Two brackets have the same name." }
        if let b = brackets.dropFirst().first(where: { $0.filter == .known && Self.numbers($0.stops) == nil }) {
            return "Give the filter strength of “\(b.name)” in stops, such as 9.8, or as R,G,B."
        }
        if [.frame, .illuminant, .custom].contains(white) && whiteText.trimmingCharacters(in: .whitespaces).isEmpty { return "Complete the white setting." }
        return output == nil ? "Choose where to save the result." : nil
    }

    mutating func add(_ photos: [URL], to id: Bracket.ID? = nil) {
        let index = brackets.firstIndex { $0.id == id } ?? 0
        let known = Set(brackets[index].photos)
        brackets[index].photos += photos.filter { !known.contains($0) }
        if !outputChosen, let first = brackets.flatMap(\.photos).first {
            output = first.deletingLastPathComponent().appending(path: "fused.exr")
        }
    }

    mutating func addBracket() {
        var n = brackets.count + 1
        while brackets.contains(where: { $0.name == "bracket \(n)" }) { n += 1 }
        brackets.append(Bracket(name: "bracket \(n)"))
    }

    static func numbers(_ text: String) -> [Double]? {
        let values = text.split(separator: ",", omittingEmptySubsequences: false).map { Double($0.trimmingCharacters(in: .whitespaces)) }
        return (values.count == 1 || values.count == 3) && !values.contains(nil) ? values.compactMap { $0 } : nil
    }

    /// Splits typed options like a shell: spaces separate, quotes group. macOS may have
    /// turned typed hyphens and quotes into dashes and curly quotes.
    static func words(_ text: String) -> [String] {
        let plain = [("—", "--"), ("–", "--"), ("“", "\""), ("”", "\""), ("‘", "'"), ("’", "'")].reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        return plain.matches(of: #/"([^"]*)"|'([^']*)'|(\S+)/#).map { String($0.1 ?? $0.2 ?? $0.3 ?? "") }
    }

    private var options: [String] {
        var args: [String] = []
        func add(_ flag: String, _ value: String, unless standard: String) { if value != standard { args += [flag, value] } }
        let text = whiteText.trimmingCharacters(in: .whitespaces)
        add("--space", space, unless: "aces")
        add("--wb", [.frame, .illuminant, .custom].contains(white) ? "\(white.rawValue):\(text)" : white.rawValue, unless: "median")
        add("--matrix", matrix.rawValue, unless: "auto")
        add("--normalize", brightness.rawValue, unless: "geomean")
        if brightness == .luminance {
            add("--luminance-constant", luminanceConstant.trimmingCharacters(in: .whitespaces), unless: "")
            add("--f-number", fNumber.trimmingCharacters(in: .whitespaces), unless: "")
        }
        add("--demosaic", demosaic.rawValue, unless: "bilinear")
        add("--align", align.rawValue, unless: "off")
        if aux { args.append("--aux") }
        return args + Self.words(other)
    }

    /// Several brackets, a filter or a mask need a manifest file.
    var manifest: Data? {
        guard brackets.count > 1 || !brackets[0].masks.isEmpty else { return nil }
        let groups: [[String: Any]] = brackets.enumerated().map { index, bracket in
            var group: [String: Any] = ["name": bracket.name, "frames": bracket.photos.map(\.path)]
            if index > 0 && bracket.filter == .measured { group["ev"] = "auto" }
            if index > 0 && bracket.filter == .known, let stops = Self.numbers(bracket.stops) { group["ev"] = stops.count == 1 ? stops[0] as Any : stops }
            for (role, url) in bracket.masks { group[role.rawValue] = url.path }
            return group
        }
        return try? JSONSerialization.data(withJSONObject: ["groups": groups], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    func manifestURL(for output: URL) -> URL { output.deletingPathExtension().appendingPathExtension("groups.json") }

    /// Files the fuse would replace.
    var existing: [URL] {
        guard let output else { return [] }
        let written = [output, output.deletingPathExtension().appendingPathExtension("json")] + (manifest == nil ? [] : [manifestURL(for: output)])
        return written.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Arguments for rawfuse. Options come first and every path is absolute, so no file
    /// name can be read as an option.
    func arguments(output: URL, force: Bool) -> [String] {
        let source = manifest == nil ? brackets[0].photos.map(\.path) : []
        let groups = manifest == nil ? [] : ["--groups", manifestURL(for: output).path]
        return groups + ["-o", output.path] + (force ? ["--force"] : []) + options + source
    }

    var commandLine: String {
        guard photoCount > 0, let output else { return "" }
        return (["rawfuse"] + arguments(output: output, force: false)).map(Self.quoted).joined(separator: " ")
    }

    static func quoted(_ word: String) -> String {
        word.wholeMatch(of: #/[\w./:,=+\-]+/#) != nil ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The raw files among dropped or chosen files and folders, by name.
    static func rawFiles(in urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return isRaw(url) ? [url] : [] }
            let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
            return (files?.compactMap { $0 as? URL } ?? []).filter(isRaw)
        }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}
