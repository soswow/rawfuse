import Foundation

/// The parts of rawfuse's JSON report that the app shows.
struct Report: Decodable {
    struct Input: Decodable { let path: String }
    struct Group: Decodable {
        struct RGB: Decodable {
            let r, g, b: Double
            enum CodingKeys: String, CodingKey { case r = "R", g = "G", b = "B" }
        }
        struct Block: Decodable {}
        struct Calibration: Decodable {
            let blocks, blocksFlagged: [Block]
            /// Most of the image disagrees with the one strength measured for the filter.
            var isUneven: Bool { 2 * blocksFlagged.count > blocks.count }
        }
        let name: String
        let ev: RGB?
        let calibration: Calibration?
        let calibrationReference: String?
        let measuredSites: Int?
    }
    /// How the image was turned from the sensor's rows and columns. Not in reports of older
    /// versions, whose images are in sensor order.
    struct Orientation: Decodable {
        let exif, sensorWidth, sensorHeight: Int
        /// The place on the sensor, row by row, of a pixel of the upright image.
        func sensorIndex(row: Int, col: Int) -> Int {
            var (r, c) = exif > 4 ? (col, row) : (row, col)
            if [3, 4, 6, 7].contains(exif) { r = sensorHeight - 1 - r }
            if [2, 3, 7, 8].contains(exif) { c = sensorWidth - 1 - c }
            return r * sensorWidth + c
        }
    }
    struct WhiteBalance: Decodable { let method: String; let multipliers: [Double] }
    struct Matrix: Decodable { let method: String; let resolved, illuminant: String?; let values: [[Double]]? }

    /// How far each lens put red and blue from green. Not in reports of older versions.
    struct Fringes: Decodable {
        struct Curve: Decodable { let applied: Bool; let edgeSites: Double }
        let method: String
        struct Lens: Decodable {
            let colours: [String: Curve]
            var moved: String? {
                let parts = ["R", "B"].compactMap { c in colours[c].flatMap { $0.applied ? String(format: "\(c) %+.2f px", $0.edgeSites) : nil } }
                return parts.isEmpty ? nil : parts.joined(separator: ", ")
            }
        }
        let lenses: [Lens]
        var text: String {
            if method == "off" { return "Not looked for" }
            if lenses.allSatisfy({ $0.moved == nil }) { return "None that a lens curve fits" }
            if lenses.count == 1, let moved = lenses[0].moved { return "Removed, \(moved) at the edge" }
            return "Removed at the edge of " + lenses.enumerated().map { "lens \($0 + 1): \($1.moved ?? "nothing")" }.joined(separator: "; ")
        }
    }

    let rawfuseVersion: String
    let command: [String]?
    private(set) var workingDirectory: String?  // Where relative paths start
    let pixelType: String?  // Of the colour: half or float
    let inputs: [Input]
    let groups: [Group]
    let width, height: Int
    let orientation: Orientation?
    let make, model, cfa, space: String
    let whiteBalance: WhiteBalance?
    let matrix: Matrix?
    let normalize, demosaic: String?
    let chromaticAberration: Fringes?
    let whiteLuminance: Double?
    let warnings: [String]?
    let explain: [Trace]?

    /// The report about an image, from a file of its own or a project.
    init?(url: URL, of image: URL) {
        struct Project: Decodable {
            struct Result: Decodable { let file: String }
            let result: Result
        }
        struct Reported: Decodable { let result: Report }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let file = try? Self.decoder.decode(Project.self, from: data).result.file {
            let place = file.hasPrefix("/") ? URL(filePath: file) : url.deletingLastPathComponent().appending(path: file)
            guard place.standardizedFileURL.path == image.standardizedFileURL.path, let project = try? Self.decoder.decode(Reported.self, from: data) else { return nil }
            self = project.result
            workingDirectory = workingDirectory.map { ProjectPath.url($0, in: url.deletingLastPathComponent()).path }  // A project names it from its own folder
        } else if let report = try? Self.decode(data) { self = report } else { return nil }
    }

    static func decode(_ data: Data) throws -> Report { try decoder.decode(Report.self, from: data) }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
}

/// How one pixel got its value: --explain in the report.
struct Trace: Decodable {
    struct Frame: Decodable {
        let input: Int
        let state: String
        let interpolated: Bool
        let raw, fraction, rate, sigma: Double?
        let black, white, exposure, weight: Double
        let response: Double?  // Not in reports of older versions
    }
    struct Site: Decodable { let value, sigma: Double?; let flags: [String] }
    struct Group: Decodable {
        let name: String
        let frames: [Frame]
        let merged: Site
        let used: Bool
        let share: Double?  // Of the value here; under 1 at a soft edge
        let gain, offset: Double
    }
    let row, col: Int
    let siteColour: String
    let groups: [Group]
    let composite, repaired: Site
    let aligned: Site?  // After the lens's colour fringes were removed
    let chromaticShift: [Double]?  // Rows, columns
    let flatFieldGain, scale: Double
    let neighbours: [Double?]?  // 3 x 3, nil when every colour was merged at the pixel
    let cameraRgb, outputRgb: [Double]
    let flags: [String]

    enum CodingKeys: String, CodingKey {
        case row, col, siteColour, groups, composite, repaired, aligned, chromaticShift, flatFieldGain, scale, cameraRgb, outputRgb, flags
        case neighbours = "neighbours3X3"  // As the decoder rewrites neighbours_3x3
    }
}

/// What tools/colorchecker.py --json writes.
struct ColourResult: Decodable {
    struct Patch: Decodable, Identifiable {
        let patch: String
        let referenceSrgb, measuredSrgb: [Double]
        let deltaE2000, deltaE2000GreysBalanced: Double
        let box: [Int]  // top, left, bottom, right
        let notes: [String]
        var id: String { patch }

        enum CodingKeys: String, CodingKey {
            case patch, referenceSrgb, measuredSrgb, box, notes
            case deltaE2000 = "deltaE2000", deltaE2000GreysBalanced = "deltaE2000GreysBalanced"
        }
    }
    struct Summary: Decodable {
        struct Row: Decodable { let mean, median, max: Double }
        let asRendered, withGreysMadeNeutral: Row
        let andGlareRemoved: Row?
    }
    /// A chart or order of the corners that fits the image far better.
    struct Suggestion: Decodable {
        let chart: String
        let corners: [[Double]]  // Row, column
    }
    let reference: String
    let patches: [Patch]
    let summary: Summary
    let brightness, luminanceConstant: Double?
    let whiteBalance, glare: [Double]?
    let warning: String?
    let suggestion: Suggestion?
}
