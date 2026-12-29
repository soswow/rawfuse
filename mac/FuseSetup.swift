import CryptoKit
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
    /// What painting it does.
    var effect: String {
        switch self {
        case .valid: "This bracket is used only inside the orange area. If you painted what is in the way, press Invert first."
        case .contribution: "Inside the orange area this bracket replaces the ones above it. Elsewhere it only fills what they could not record."
        case .calibration: "The filter’s strength is measured only inside the orange area."
        case .drift: "The orange area does not go through the filter. It shows how much the light changed between the brackets."
        }
    }
    /// These describe a filter and mean nothing without one.
    var needsFilter: Bool { self == .calibration || self == .drift }
}

/// What tells the photos of one bracket apart.
struct Exposure: Hashable {
    var time: Double, aperture: Double?, iso: Double?
    /// How bright the photo gets.
    var amount: Double { time * (iso ?? 100) / pow(aperture ?? 1, 2) }
    /// How many stops brighter than another photo.
    func stops(above other: Exposure) -> Float { Float((log2(amount / other.amount) * 10).rounded() / 10) }
}

struct Bracket: Identifiable, Equatable {
    enum Filter: String, CaseIterable { case none, measured, known }
    let id = UUID()
    var name: String
    var photos: [URL] = []
    /// Neither the darkest nor the brightest, in a bracket shot in order.
    var middlePhoto: URL? { photos.isEmpty ? nil : photos[photos.count / 2] }
    var filter = Filter.none
    var stops = ""  // One number, or R,G,B
    /// The two switches that make up `filter`. Turned on, a filter is measured first.
    var isFiltered: Bool {
        get { filter != .none }
        set { if newValue != isFiltered { filter = newValue ? .measured : .none } }
    }
    var measuresFilter: Bool {
        get { filter == .measured }
        set { filter = newValue ? .measured : .known }
    }
    var reference: Bracket.ID?  // The filter is measured against this one; nil: the nearest before
    var matchGlare = true
    var masks: [MaskRole: URL] = [:]
}

enum Align: String, CaseIterable, Codable { case off, apply, report }
enum White: String, CaseIterable, Codable { case median, reference, frame, illuminant, custom }
enum MatrixChoice: String, CaseIterable, Codable { case auto, spectral, metadata, adobe }
enum Brightness: String, CaseIterable, Codable { case geomean, luminance, none, custom }
enum Demosaic: String, CaseIterable, Codable { case bilinear, mhc, splat }

/// The paths in a project start at its folder, so that the folder can be moved or renamed.
/// Those of files outside it stay absolute.
enum ProjectPath {
    static func relative(_ path: String, to folder: URL) -> String {
        guard path.hasPrefix("/") else { return path }
        let url = URL(filePath: path).standardized
        // The same place can have two names, such as one through a symbolic link.
        return below(url, folder.standardized) ??
            below(url.deletingLastPathComponent().resolvingSymlinksInPath().appending(path: url.lastPathComponent), folder.resolvingSymlinksInPath()) ?? path
    }
    private static func below(_ url: URL, _ folder: URL) -> String? {
        let path = url.path, base = folder.path
        return path == base ? "." : path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : nil
    }

    static func url(_ path: String, in folder: URL) -> URL { path.hasPrefix("/") ? URL(filePath: path) : folder.appending(path: path).standardized }

    /// As a word of a command, which must not look like an option.
    static func word(_ word: String, in folder: URL) -> String {
        let path = relative(word, to: folder)
        return path != word && path.hasPrefix("-") ? "./" + path : path
    }

    /// A report whose paths start at the working directory it names. `project` is the folder
    /// of the project it was in.
    static func report(_ report: [String: Any], in project: URL? = nil) -> [String: Any] {
        guard var place = report["working_directory"] as? String else { return report }
        if !place.hasPrefix("/"), let project { place = url(place, in: project).path }
        let folder = URL(filePath: place, directoryHint: .isDirectory)
        func plain(_ value: Any) -> Any {
            switch value {
            case let text as String: relative(text, to: folder)
            case let list as [Any]: list.map(plain)
            case let object as [String: Any]:
                // Bracket names and references are identifiers, even when they look like paths.
                object.reduce(into: [String: Any]()) { result, item in
                    switch item.key {
                    case "name", "group", "calibration_reference", "borrowed_from": result[item.key] = item.value
                    default: result[item.key] = plain(item.value)
                    }
                }
            default: value
            }
        }
        var result = report.mapValues(plain)
        result["command"] = (report["command"] as? [String])?.map { word($0, in: folder) }
        result["working_directory"] = place
        return result
    }
}

/// An image that was fused, the digest of what it was made from and rawfuse's report about it.
struct FusedResult: Equatable {
    let url: URL, digest: String
    var report: Data?  // Its paths start at its working directory

    /// As a project file has it: the report, the image and what it was made from.
    func record(in file: URL) -> [String: Any] {
        var record = report.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let folder = file.deletingLastPathComponent()
        (record["file"], record["made_from"]) = (ProjectPath.relative(url.path, to: folder), digest)
        // The brackets are in this file, whatever it was called when they were fused.
        if var command = record["command"] as? [String], let i = command.firstIndex(of: "--groups"), i + 1 < command.count {
            command[i + 1] = (record["working_directory"] as? String).map { ProjectPath.word(file.path, in: URL(filePath: $0, directoryHint: .isDirectory)) } ?? file.path
            record["command"] = command
        }
        if let place = record["working_directory"] as? String { record["working_directory"] = ProjectPath.relative(place, to: folder) }
        return record
    }

    /// The report that rawfuse wrote to a file, without that file's name in the command. With the
    /// file it read the brackets from they are kept too, because the project may change later.
    static func report(at url: URL, brackets: URL? = nil) -> Data? {
        guard let data = try? Data(contentsOf: url), var report = try? JSONSerialization.jsonObject(with: data) as? [String: Any], report["rawfuse_version"] != nil else { return nil }
        if var command = report["command"] as? [String], let i = command.firstIndex(of: "--report"), i + 1 < command.count {
            command.removeSubrange(i...i + 1)
            report["command"] = command
        }
        if let brackets, (report["command"] as? [String])?.contains("--groups") == true, let data = try? Data(contentsOf: brackets) {
            report["brackets"] = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["groups"]
        }
        return try? JSONSerialization.data(withJSONObject: ProjectPath.report(report), options: .sortedKeys)
    }
}

/// Everything the Fuse panel sets, and the rawfuse command it stands for. Its project file,
/// "….project.json", is also the manifest that rawfuse reads.
struct FuseSetup: Equatable {
    var brackets = [Bracket(name: "main")] {
        didSet {
            guard brackets.map(\.photos) != oldValue.map(\.photos) else { return }
            if photoCount == 0 && isKnown { (file, saved, canMove, result, outputChosen) = (nil, nil, true, nil, false) }  // The next photos are another project
            nameResult()
        }
    }
    var chart: ChartMemory.Mark?  // The colour chart marked in these photos
    var file: URL?                // The project file, once opened or saved
    private var saved: Data?      // What the project file holds, apart from the result and with absolute paths
    private(set) var canMove = true  // Unlike a file of earlier versions, with absolute paths to its own folder
    var result: FusedResult?      // The last image made of this project
    var output: URL?
    var outputChosen = false      // By the user, so adding photos no longer moves it
    var align = Align.off
    var space = "aces"
    var white = White.median
    var whiteText = ""
    var matrix = MatrixChoice.auto
    var brightness = Brightness.geomean
    var brightnessText = "", luminanceConstant = "", fNumber = ""
    var demosaic = Demosaic.bilinear
    var removeFringes = true
    var aux = true     // Flags, frame counts and sources
    var noise = false  // Its three channels take more space than the image
    var other = ""

    static let rawExtensions: Set<String> = ["dng", "cr2", "cr3", "nef", "nrw", "arw", "raf", "orf", "rw2", "pef", "srw", "3fr", "iiq", "raw"]
    static func isRaw(_ url: URL) -> Bool { rawExtensions.contains(url.pathExtension.lowercased()) }

    /// The photos that show the same view as these: from a tripod, all that are fused with them.
    func sameView(as photos: [String]) -> [String] {
        let all = brackets.flatMap(\.photos).map { $0.standardizedFileURL.path }
        return align == .off && !Set(all).isDisjoint(with: photos) ? photos + all.filter { !photos.contains($0) } : photos
    }

    var photoCount: Int { brackets.reduce(0) { $0 + $1.photos.count } }

    /// Why this cannot be fused yet.
    var problem: String? {
        if photoCount == 0 { return "Add photos first." }
        if let empty = brackets.first(where: \.photos.isEmpty) { return "“\(empty.name)” has no photos." }
        if Set(brackets.map(\.name)).count < brackets.count { return "Two brackets have the same name." }
        // These paths and replacement decisions belong to the app's Save and Fuse dialogs.
        let managed = ["-o", "--output", "--report", "--groups", "--force", "--write-cfa"]
        if let option = Self.words(other).first(where: managed.contains) {
            return "Remove \(option) from Other options. Use Terminal to control input and output files directly."
        }
        if let filterProblem { return filterProblem }
        if let b = brackets.dropFirst().first(where: { $0.filter != .none && reference(of: $0) == nil }) {
            return "“\(b.name)” needs an unfiltered bracket to compare with."
        }
        switch white {
        case .custom where multipliers == nil: return "Give the white as three multipliers, such as 2.0,1,1.6."
        case .illuminant where trimmedWhite.isEmpty: return "Name the light that should look white, such as D55."
        case .frame where Int(trimmedWhite).map((1...brackets[0].photos.count).contains) != true: return "Give the number of the photo with the right white, from 1 to \(brackets[0].photos.count)."
        default: break
        }
        if brightness == .custom && brightnessNumber == nil { return "Give the brightness as a number above 0, such as 0.0138. Colour check measures it on a chart." }
        return output == nil ? "Choose where to save the result." : nil
    }

    // A missing or invalid ev would silently lose the filter on reopening the project.
    private var filterProblem: String? {
        if brackets.first?.isFiltered == true {
            return "The main bracket has a dark filter. Move an unfiltered bracket to the top or turn off Dark filter."
        }
        for b in brackets.dropFirst() where b.filter == .known {
            guard let values = Self.numbers(b.stops), values.allSatisfy({ (0...64).contains($0) }) else {
                return "Give the filter strength of “\(b.name)” in stops from 0 to 64, as one number or R,G,B."
            }
        }
        return nil
    }

    mutating func add(_ photos: [URL], to id: Bracket.ID? = nil) {
        let index = brackets.firstIndex { $0.id == id } ?? 0
        var known = Set(brackets[index].photos)
        brackets[index].photos += photos.filter { known.insert($0).inserted }
    }

    /// Results that started fuses have yet to write, in any window.
    static var reserved = Set<String>()

    /// Names the result after its photos, beside the first of them, unless the user chose a
    /// place. A name in use gets a number, so that no earlier result is replaced.
    mutating func nameResult() {
        guard !outputChosen else { return }
        guard let first = brackets.flatMap(\.photos).first else { output = nil; return }
        let folder = first.deletingLastPathComponent(), name = Self.resultName(for: brackets.flatMap(\.photos))
        output = (1...).lazy.map { folder.appending(path: name + ($0 == 1 ? "" : "-\($0)") + ".exr") }
            .first { url in !Self.reserved.contains(url.path) && !([url, Self.oldReport(of: url)] + Self.projects(beside: url)).contains { FileManager.default.fileExists(atPath: $0.path) } }
    }

    /// "0A1A6803-6809" for 0A1A6803.CR3 to 0A1A6809.CR3.
    static func resultName(for photos: [URL]) -> String {
        let names = photos.map { $0.deletingPathExtension().lastPathComponent }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard let first = names.first, let last = names.last else { return "fused" }
        if first == last { return first + "-fused" }  // Not the photo's own name, which other programs use
        let number = last.reversed().prefix { $0.isASCII && $0.isNumber }.count
        let start = last.dropLast(number)
        let same = number > 0 && first.hasPrefix(start) && first.dropFirst(start.count).allSatisfy { $0.isASCII && $0.isNumber } && first.count > start.count
        return first + "-" + (same ? String(last.suffix(number)) : last)
    }

    mutating func addBracket() {
        var n = brackets.count + 1
        while brackets.contains(where: { $0.name == "bracket \(n)" }) { n += 1 }
        brackets.append(Bracket(name: "bracket \(n)"))
    }

    /// The main bracket has no filter and nothing before it to replace.
    func roles(for bracket: Bracket) -> [MaskRole] {
        bracket.id == brackets.first?.id ? [.valid] : MaskRole.allCases.filter { !$0.needsFilter || bracket.filter != .none }
    }

    /// The unfiltered brackets that a filter can be measured against. The main bracket has no filter.
    func references(for bracket: Bracket) -> [Bracket] {
        brackets.enumerated().filter { $0.element.id != bracket.id && ($0.offset == 0 || $0.element.filter == .none) }.map(\.element)
    }

    func reference(of bracket: Bracket) -> Bracket? {
        let all = references(for: bracket)
        if let chosen = all.first(where: { $0.id == bracket.reference }) { return chosen }
        let before = brackets.prefix { $0.id != bracket.id }
        return all.last { candidate in before.contains { $0.id == candidate.id } } ?? all.first
    }

    mutating func moveUp(_ id: Bracket.ID) {
        guard let i = brackets.firstIndex(where: { $0.id == id }), i > 0 else { return }
        brackets.swapAt(i, i - 1)
    }

    /// Returns the brackets that photos in shooting order seem to hold, or one when there
    /// is no such pattern. Brackets shot in a row run from dark to bright, or back, again
    /// and again. In another order, such as 0 − +, they repeat their exposures.
    static func brackets(in photos: [URL], _ exposures: [Exposure?]) -> [[URL]] {
        let amounts = exposures.compactMap { $0?.amount }
        guard amounts.count == photos.count else { return [photos] }
        for direction in [1.0, -1] {
            var runs: [[URL]] = []
            for i in photos.indices {
                if i == 0 || (amounts[i] - amounts[i - 1]) * direction <= 0 { runs.append([]) }
                runs[runs.count - 1].append(photos[i])
            }
            if runs.allSatisfy({ $0.count > 2 }) { return runs }
        }
        var parts: [[URL]] = [], seen = Set<Exposure>()
        for (photo, exposure) in zip(photos, exposures) {
            guard let exposure else { return [photos] }
            if parts.isEmpty || !seen.insert(exposure).inserted {
                parts.append([])
                seen = [exposure]
            }
            parts[parts.count - 1].append(photo)
        }
        return parts.allSatisfy { $0.count > 1 } ? parts : [photos]
    }

    /// Keeps the first part in the bracket and puts each other one into a new bracket after it.
    mutating func split(_ id: Bracket.ID, into parts: [[URL]]) {
        guard let index = brackets.firstIndex(where: { $0.id == id }), Set(parts.joined()) == Set(brackets[index].photos) else { return }
        brackets[index].photos = parts[0]
        for (i, part) in parts.dropFirst().enumerated() {
            addBracket()
            var new = brackets.removeLast()
            new.photos = part
            brackets.insert(new, at: index + 1 + i)
        }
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

    /// The white as chosen in the menu. Another choice starts without the text of the last one.
    var chosenWhite: White {
        get { white }
        set { if newValue != white { (white, whiteText) = (newValue, "") } }
    }

    /// The white setting in one word, as rawfuse takes it.
    private var whiteChoice: String {
        switch white {
        case .custom: "custom:\(multipliers.map(Self.text) ?? trimmedWhite)"
        case .frame, .illuminant: "\(white.rawValue):\(trimmedWhite)"
        case .median, .reference: white.rawValue
        }
    }
    private var trimmedWhite: String { whiteText.trimmingCharacters(in: .whitespaces) }
    private var multipliers: [Double]? { Self.numbers(whiteText).flatMap { $0.count == 3 && $0.allSatisfy { $0 > 0 && $0.isFinite } ? $0 : nil } }
    private var trimmedBrightness: String { brightnessText.trimmingCharacters(in: .whitespaces) }
    private var brightnessNumber: Double? { Double(trimmedBrightness).flatMap { $0 > 0 && $0.isFinite ? $0 : nil } }
    /// Always the same text for the same multipliers, however they were typed.
    private static func text(_ multipliers: [Double]) -> String {
        multipliers.map { let short = String(format: "%.4f", $0); return Double(short) == $0 ? short : "\($0)" }.joined(separator: ",")
    }

    /// The white in a project file, such as {"type": "custom", "multipliers": [2, 1, 1.6]}.
    private struct WhiteSetting: Codable {
        var type: White, multipliers: [Decimal]?, light: String?, frame: Int?

        init(_ setup: FuseSetup) {
            type = setup.white
            switch type {
            case .custom: multipliers = setup.multipliers.map { $0.compactMap { Decimal(string: "\($0)") } }
            case .illuminant: light = setup.trimmedWhite
            case .frame: frame = Int(setup.trimmedWhite)
            case .median, .reference: break
            }
        }

        var text: String? {
            switch type {
            case .custom: multipliers.flatMap { $0.count == 3 ? FuseSetup.text($0.map { NSDecimalNumber(decimal: $0).doubleValue }) : nil }
            case .illuminant: light
            case .frame: frame.map(String.init)
            case .median, .reference: ""
            }
        }
    }
    /// Earlier versions wrote the white in one word, as rawfuse takes it.
    private enum SavedWhite: Codable {
        case parts(WhiteSetting), word(String)
        init(from decoder: Decoder) throws {
            if let word = try? decoder.singleValueContainer().decode(String.self) { self = .word(word) } else { self = .parts(try WhiteSetting(from: decoder)) }
        }
        func encode(to encoder: Encoder) throws {
            switch self {
            case .parts(let parts): try parts.encode(to: encoder)
            case .word(let word): try word.encode(to: encoder)
            }
        }
    }

    /// What a brackets file keeps besides the brackets and the chart. Only the app reads it.
    private struct Settings: Codable {
        var space: String?, white: SavedWhite?
        var brightness_number, luminance_constant, f_number, other_options: String?
        var matrix: MatrixChoice?, brightness: Brightness?, demosaic: Demosaic?, align: Align?
        var remove_fringes, aux, noise: Bool?  // Earlier versions saved the noise with aux
    }
    private var settings: Settings {
        let typed = brightness == .luminance
        return Settings(space: space, white: .parts(WhiteSetting(self)), brightness_number: brightness == .custom ? trimmedBrightness : nil, luminance_constant: typed ? luminanceConstant : nil, f_number: typed ? fNumber : nil,
                        other_options: other.isEmpty ? nil : other, matrix: matrix, brightness: brightness, demosaic: demosaic, align: align,
                        remove_fringes: removeFringes, aux: aux, noise: noise)
    }
    /// Takes over a file's settings. What it leaves out goes back to the default.
    private mutating func apply(_ settings: Settings) throws {
        let standard = FuseSetup()
        switch settings.white {
        case nil: (white, whiteText) = (standard.white, "")
        case .parts(let saved):
            guard let text = saved.text else { throw Failure("its white is incomplete") }
            (white, whiteText) = (saved.type, text)
        case .word(let word):
            let parts = word.split(separator: ":", maxSplits: 1)
            guard let choice = parts.first.flatMap({ White(rawValue: String($0)) }) else { throw Failure("its white is unknown") }
            (white, whiteText) = (choice, parts.count > 1 ? String(parts[1]) : "")
        }
        (space, matrix, brightness) = (settings.space ?? standard.space, settings.matrix ?? standard.matrix, settings.brightness ?? standard.brightness)
        brightnessText = settings.brightness_number ?? ""
        (luminanceConstant, fNumber) = (settings.luminance_constant ?? "", settings.f_number ?? "")
        (demosaic, align) = (settings.demosaic ?? standard.demosaic, settings.align ?? standard.align)
        (removeFringes, other) = (settings.remove_fringes ?? standard.removeFringes, settings.other_options ?? "")
        (aux, noise) = (settings.aux ?? standard.aux, settings.noise ?? standard.noise)
    }

    private var options: [String] {
        var args: [String] = []
        func add(_ flag: String, _ value: String, unless standard: String) { if value != standard { args += [flag, value] } }
        add("--space", space, unless: "aces")
        add("--wb", whiteChoice, unless: "median")
        add("--matrix", matrix.rawValue, unless: "auto")
        add("--normalize", brightness == .custom ? "custom:\(trimmedBrightness)" : brightness.rawValue, unless: "geomean")
        if brightness == .luminance {
            add("--luminance-constant", luminanceConstant.trimmingCharacters(in: .whitespaces), unless: "")
            add("--f-number", fNumber.trimmingCharacters(in: .whitespaces), unless: "")
        }
        add("--demosaic", demosaic.rawValue, unless: "bilinear")
        if !removeFringes { args += ["--ca", "off"] }
        add("--align", align.rawValue, unless: "off")
        if aux { args.append("--flags") }
        if noise { args.append("--variance") }
        return args + Self.words(other)
    }

    /// Several brackets, a filter or a mask can only be described by a manifest file.
    private var needsManifest: Bool { brackets.count > 1 || !brackets[0].masks.isEmpty }
    /// The chart, if it is in these photos and they all show it in the same place.
    private var ownChart: ChartMemory.Mark? {
        guard align == .off, let chart, chart.isIn(brackets.flatMap(\.photos).map { $0.standardizedFileURL.path }) else { return nil }
        return chart
    }
    private var hasSettings: Bool { options != FuseSetup().options }

    /// The project: the brackets, the chart in them and the settings.
    private func root(in folder: URL? = nil) -> [String: Any] {
        var root: [String: Any] = ["groups": groups(in: folder)]
        root["settings"] = (try? JSONEncoder().encode(settings)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        root["chart"] = ownChart?.json(in: folder)
        return root
    }
    /// The long report comes last.
    private static func text(_ root: [String: Any]) -> Data? {
        let parts = ["groups", "settings", "chart", "result"].compactMap { key -> String? in
            guard let value = root[key], let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
            return "  \"\(key)\" : " + String(decoding: data, as: UTF8.self).replacing("\n", with: "\n  ")
        }
        return parts.isEmpty ? nil : Data(("{\n" + parts.joined(separator: ",\n") + "\n}\n").utf8)
    }

    /// The project as a fuse saves it.
    var manifest: Data? { output.flatMap { project(for: manifestURL(for: $0)) } }

    private func project(for file: URL) -> Data? {
        var root = root(in: file.deletingLastPathComponent())
        root["result"] = result?.record(in: file)
        return Self.text(root)
    }

    /// Saving would keep something. A marked chart alone is remembered without a project.
    var isEdited: Bool { saved.map { $0 != Self.text(root()) } ?? (photoCount > 0 && (needsManifest || hasSettings)) }

    /// Opened or saved before, if perhaps under the name of earlier versions.
    var isKnown: Bool { saved != nil }

    /// Where the project is saved.
    var projectURL: URL? { file ?? output.map(manifestURL) }

    mutating func save(to url: URL) throws {
        if let filterProblem { throw Failure(filterProblem) }
        guard let data = project(for: url) else { throw Failure("The project cannot be written.") }
        try data.write(to: url, options: .atomic)
        (file, canMove) = (url, true)
        outputChosen = true  // The result now belongs to this project
        settle()
    }

    /// Takes the project as it is now for saved.
    mutating func settle() { saved = Self.text(root()) }

    /// Notes a finished fuse, also in the project file it was made from.
    mutating func finish(_ new: FusedResult) throws {
        let own = manifestURL(for: new.url)
        if file == own { result = new }
        guard let data = try? Data(contentsOf: own), var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        root["result"] = new.record(in: own)
        try Self.text(root)?.write(to: own, options: .atomic)
    }

    /// The result was made from these photos, masks and settings.
    var isResultCurrent: Bool {
        guard let result, [digest(for: result.url), digest()].contains(result.digest) else { return false }
        func date(_ url: URL) -> Date? { try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date }
        guard let made = date(result.url) else { return false }
        // A photo's date comes from the camera, whose clock may be ahead, so only its presence counts.
        return brackets.allSatisfy { bracket in
            bracket.photos.allSatisfy { date($0) != nil } &&
                roles(for: bracket).compactMap { bracket.masks[$0] }.allSatisfy { date($0).map { $0 <= made } ?? false }
        }
    }

    /// A result of a project that does not name it: the image beside it, called the same.
    private func unnamedResult(_ url: URL) -> FusedResult? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let report = FusedResult.report(at: Self.oldReport(of: url)), command = report.flatMap { try? Report.decode($0) }?.command
        let folder = report.flatMap { try? Report.decode($0) }?.workingDirectory.map { URL(filePath: $0, directoryHint: .isDirectory) }
        func plain(_ command: [String]) -> [String] {
            var command = command.filter { $0 != "--force" }.map { word in folder.map { ProjectPath.word(word, in: $0) } ?? word }
            if let i = command.firstIndex(of: "--groups"), i + 1 < command.count { command.remove(at: i + 1) }  // Its name has changed
            return command
        }
        let wanted = plain(arguments(output: url, force: false))
        let isSame = command.map(plain).map { $0 == wanted || $0.map { $0 == "--aux" ? "--flags" : $0 } == wanted } ?? false  // Saving the noise too made no other image
        return FusedResult(url: url, digest: isSame ? digest(for: url) : "", report: report)
    }
    /// The brackets, with paths that start at `folder` or else are absolute.
    private func groups(in folder: URL?) -> [[String: Any]] {
        func path(_ url: URL) -> String { folder.map { ProjectPath.relative(url.path, to: $0) } ?? url.path }
        return brackets.enumerated().map { index, bracket in
            var group: [String: Any] = ["name": bracket.name, "frames": bracket.photos.map(path)]
            if index > 0 && bracket.filter == .measured { group["ev"] = "auto" }
            if index > 0 && bracket.filter == .known, let stops = Self.numbers(bracket.stops) { group["ev"] = stops.count == 1 ? stops[0] as Any : stops }
            let filtered = index > 0 && bracket.filter != .none
            if filtered, let reference = reference(of: bracket) { group["calibration_reference"] = reference.name }
            if index > 0 && !bracket.matchGlare { group["match"] = "none" }
            for role in roles(for: bracket) { if let url = bracket.masks[role] { group[role.rawValue] = path(url) } }
            return group
        }
    }

    /// Reads a brackets file, such as the one a fuse saves beside its result. One without
    /// settings, as earlier versions and people write them, leaves the settings as they are.
    mutating func load(_ url: URL) throws {
        struct Manifest: Decodable {
            enum Strength: Decodable {
                case measured, known([Double])
                init(from decoder: Decoder) throws {
                    let value = try decoder.singleValueContainer()
                    if let one = try? value.decode(Double.self) { self = .known([one]) }
                    else if let three = try? value.decode([Double].self) { self = .known(three) }
                    else if try value.decode(String.self) == "auto" { self = .measured }
                    else { throw DecodingError.dataCorruptedError(in: value, debugDescription: "ev") }
                }
            }
            struct Group: Decodable {
                let name: String, frames: [String], ev: Strength?
                let valid_mask, contribution_mask, calibration_mask, drift_mask, calibration_reference, match: String?
            }
            struct Result: Decodable { let file: String, made_from: String? }
            let groups: [Group], result: Result?
        }
        let data = try Data(contentsOf: url)
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data), !manifest.groups.isEmpty else {
            throw Failure("\(url.lastPathComponent) does not describe brackets.")
        }
        struct Extras: Decodable { let settings: Settings? }
        var fresh = self
        do { if let settings = try JSONDecoder().decode(Extras.self, from: data).settings { try fresh.apply(settings) } }
        catch { throw Failure("\(url.lastPathComponent) has settings that this version does not know.") }
        let folder = url.deletingLastPathComponent()
        func file(_ path: String) -> URL { ProjectPath.url(path, in: folder) }
        var new = manifest.groups.map { group in
            var bracket = Bracket(name: group.name, photos: group.frames.map(file))
            switch group.ev {
            case .measured: bracket.filter = .measured
            case .known(let stops): (bracket.filter, bracket.stops) = (.known, stops.map { "\($0)" }.joined(separator: ","))
            case nil: break
            }
            bracket.matchGlare = group.match != "none"
            let masks: [(MaskRole, String?)] = [(.valid, group.valid_mask), (.contribution, group.contribution_mask), (.calibration, group.calibration_mask), (.drift, group.drift_mask)]
            for (role, path) in masks { if let path { bracket.masks[role] = file(path) } }
            return bracket
        }
        guard new[0].filter == .none else { throw Failure("The first bracket in \(url.lastPathComponent) has a filter. Put an unfiltered one first.") }
        for (i, group) in manifest.groups.enumerated() where group.ev != nil {
            // Without a name rawfuse compares with the first bracket.
            let name = group.calibration_reference ?? new[0].name
            guard let reference = new.first(where: { $0.name == name }), !reference.isFiltered else {
                throw Failure("“\(group.name)” must compare with an unfiltered bracket. Check “\(name)” in \(url.lastPathComponent).")
            }
            new[i].reference = reference.id
        }
        self = fresh
        outputChosen = false
        brackets = new
        (chart, self.file, result) = (ChartMemory.mark(in: url), url, nil)
        canMove = manifest.groups.allSatisfy { group in
            (group.frames + [group.valid_mask, group.contribution_mask, group.calibration_mask, group.drift_mask].compactMap { $0 })
                .allSatisfy { ProjectPath.relative($0, to: folder) == $0 }
        }
        let name = url.lastPathComponent
        if let ending = Self.endings.first(where: name.hasSuffix) {
            (output, outputChosen) = (folder.appending(path: name.dropLast(ending.count) + ".exr"), true)
            if ending != Self.endings[0] { self.file = nil }  // Saved under the new name from now on
        }
        if let made = manifest.result {
            let image = file(made.file), root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            var report = root?["result"] as? [String: Any] ?? [:]
            (report["file"], report["made_from"]) = (nil, nil)
            // Earlier versions had the report in a file of its own.
            let own = report.isEmpty ? FusedResult.report(at: Self.oldReport(of: image)) : try? JSONSerialization.data(withJSONObject: ProjectPath.report(report, in: folder), options: .sortedKeys)
            // The digest of earlier versions would not survive a move.
            result = FusedResult(url: image, digest: made.made_from == digest() ? digest(for: image) : made.made_from ?? "", report: own)
        }
        else if outputChosen, let output { result = unnamedResult(output) }
        settle()
    }

    /// How many times a mask file is used, over all brackets.
    func uses(of mask: URL?) -> Int { brackets.reduce(0) { $0 + $1.masks.values.count { $0 == mask } } }

    /// Where to save a painted mask: its own file, unless that serves another purpose
    /// already, or else a new one beside the result.
    func maskURL(for bracket: Bracket, _ role: MaskRole, of mask: Mask) -> URL? {
        let shared = brackets.contains { other in other.masks.contains { $0.value == mask.url && !(other.id == bracket.id && $0.key == role) } }
        if mask.isOwnFile && !shared { return mask.url }
        guard let output else { return nil }
        let name = [output.deletingPathExtension().lastPathComponent, bracket.name, role.rawValue.replacing("_", with: "-")].joined(separator: "-").replacing("/", with: "-")
        return (1...).lazy.map { output.deletingLastPathComponent().appending(path: name + ($0 == 1 ? "" : "-\($0)") + ".png") }
            .first { !FileManager.default.fileExists(atPath: $0.path) }
    }

    /// How the name of a project ends, now and in earlier versions.
    private static let endings = [".project.json", ".groups.json"]
    static func projects(beside image: URL) -> [URL] {
        endings.map { image.deletingLastPathComponent().appending(path: image.deletingPathExtension().lastPathComponent + $0) }
    }
    func manifestURL(for output: URL) -> URL { Self.projects(beside: output)[0] }
    /// The report that rawfuse writes by itself.
    static func oldReport(of image: URL) -> URL { image.deletingPathExtension().appendingPathExtension("json") }

    /// The save dialog approves only the EXR. Its neighbouring project needs its own
    /// confirmation, and replacing just that project must not enable --force for the EXR.
    func replacements(approved: URL? = nil) -> (confirm: [URL], force: Bool) {
        guard let output else { return ([], false) }
        let existing = [output, manifestURL(for: output)].filter { $0.path != file?.path && FileManager.default.fileExists(atPath: $0.path) }
        return (existing.filter { $0 != approved }, existing.contains(output))
    }

    /// Arguments for rawfuse. Options come first and every path is absolute, so no file
    /// name can be read as an option.
    func arguments(output: URL, force: Bool, manifest: URL? = nil) -> [String] {
        let input = needsManifest ? ["--groups", (manifest ?? manifestURL(for: output)).path] : []
        return input + ["-o", output.path] + (force ? ["--force"] : []) + options + plainPhotos
    }

    /// A project may be edited and saved while the fuse waits for another window.
    /// Keep the groups selected at start, with absolute paths for the temporary file.
    func queuedArguments(output: URL, force: Bool, in scratch: URL) throws -> [String] {
        let snapshot = Self.queuedBrackets(in: scratch)
        if needsManifest {
            try JSONSerialization.data(withJSONObject: ["groups": groups(in: nil)]).write(to: snapshot, options: .atomic)
        }
        return arguments(output: output, force: force, manifest: snapshot)
    }
    static func queuedBrackets(in scratch: URL) -> URL { scratch.appending(path: "queued.groups.json") }
    /// The photos in the command, when it needs no project.
    private var plainPhotos: [String] { needsManifest ? [] : brackets[0].photos.map(\.path) }

    /// Changes when the same photos would be fused in another way, whatever the result is called.
    var recipe: [String] { recipe(in: nil) }
    private func recipe(in folder: URL?) -> [String] {
        let brackets = needsManifest ? try? JSONSerialization.data(withJSONObject: groups(in: folder), options: .sortedKeys) : nil
        // The words of the first version, so that its projects still fit their images.
        return (needsManifest ? ["--groups", "/.groups.json"] : []) + ["-o", "/"] + options.map { $0 == "--flags" ? "--aux" : $0 } + plainPhotos.map { path in folder.map { ProjectPath.relative(path, to: $0) } ?? path } + [brackets.map { String(decoding: $0, as: UTF8.self) } ?? ""]
    }

    /// Names the recipe of an image in a project file. The paths start at the image's folder, so
    /// that they can move together. Without the image: as earlier versions did, with absolute paths.
    func digest(for image: URL? = nil) -> String { SHA256.hash(data: Data(recipe(in: image?.deletingLastPathComponent()).joined(separator: "\0").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }

    var commandLine: String {
        guard photoCount > 0, let output else { return "" }
        return (["rawfuse"] + arguments(output: output, force: false)).map(Self.quoted).joined(separator: " ")
    }

    static func quoted(_ word: String) -> String {
        word.wholeMatch(of: #/[\w./:,=+\-]+/#) != nil ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Files opened together, one list for each window: loose photos are one stack, each
    /// folder is another, and so is every other file.
    static func stacks(in urls: [URL]) -> [[URL]] {
        let loose = urls.filter(isRaw)
        return (loose.isEmpty ? [] : [loose]) + urls.filter { !isRaw($0) }.map { [$0] }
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
