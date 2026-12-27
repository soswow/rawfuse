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
    struct WhiteBalance: Decodable { let method: String; let multipliers: [Double] }
    struct Matrix: Decodable { let method: String; let resolved, illuminant: String?; let values: [[Double]]? }

    let rawfuseVersion: String
    let command: [String]?
    let workingDirectory: String?
    let inputs: [Input]
    let groups: [Group]
    let width, height: Int
    let make, model, cfa, space: String
    let whiteBalance: WhiteBalance?
    let matrix: Matrix?
    let normalize, demosaic: String?
    let whiteLuminance: Double?
    let warnings: [String]?
    let explain: [Trace]?

    init?(url: URL) {
        guard let data = try? Data(contentsOf: url), let report = try? Self.decode(data) else { return nil }
        self = report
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
        let gain, offset: Double
    }
    let row, col: Int
    let siteColour: String
    let groups: [Group]
    let composite, repaired: Site
    let flatFieldGain, scale: Double
    let neighbours: [Double?]?  // 3 x 3, nil when every colour was merged at the pixel
    let cameraRgb, outputRgb: [Double]
    let flags: [String]

    enum CodingKeys: String, CodingKey {
        case row, col, siteColour, groups, composite, repaired, flatFieldGain, scale, cameraRgb, outputRgb, flags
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
    let luminanceConstant: Double?
    let whiteBalance, glare: [Double]?
    let warning: String?
    let suggestion: Suggestion?
}
