import Foundation
import simd

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Calls a bridge function with a buffer for its error message.
func bridged<T>(_ call: (UnsafeMutablePointer<CChar>, Int32) -> T?) throws -> T {
    var message = [CChar](repeating: 0, count: 1024)
    guard let result = call(&message, Int32(message.count)) else { throw Failure(String(cString: message)) }
    return result
}

/// The meaning of each bit in rawfuse's flags channel, in bit order.
struct Flag: Identifiable {
    let id: Int
    let name, meaning: String
    let colour: SIMD3<Float>  // sRGB

    static let all: [Flag] = [
        ("LOWER_BOUND", "Clipped everywhere: the value is a minimum", [1, 0.2, 0.2]),
        ("FROM_ND", "Measured through a filter", [0.3, 0.6, 1]),
        ("MOVING", "Moved or flickered: disagreeing frames left out", [1, 0.8, 0]),
        ("FILLED", "Filled from neighbours", [0.8, 0.4, 1]),
        ("MISSING", "No frame measured it", [1, 0, 1]),
        ("INCONSISTENT", "Contradicts another frame or group", [1, 0.5, 0]),
        ("FLOORED", "Raised to the output floor", [0.5, 0.5, 0.5]),
        ("ADJACENT_CLIP_FALLBACK", "Only readings beside clipping", [1, 0.6, 0.6]),
        ("UNCOVERED", "Outside every mask", [0.2, 0.3, 0.5]),
        ("RECONSTRUCTED", "Highlight colour estimated", [0, 0.9, 0.7]),
        ("EDGE_RATIO", "Steep edge: colour by ratio", [0.6, 1, 0.3]),
    ].enumerated().map { Flag(id: $0.offset, name: $0.element.0, meaning: $0.element.1, colour: $0.element.2) }
}

/// One pixel with every channel of the file.
struct PixelReading: Equatable {
    let row, col: Int
    let values: [String: Double]

    // A diagnostic mosaic has Y alongside variance and flags. Dictionary order is arbitrary.
    var rgb: [Double] { ["R", "G", "B"].map { values[$0] ?? values["Y"] ?? values.values.first ?? 0 } }
    var source: Int? {
        guard let value = values["source"], let id = UInt16(exactly: value) else { return nil }
        return Int(id)
    }
    var flags: [Flag] {
        guard let value = values["flags"], let bits = UInt32(exactly: value) else { return [] }
        return Flag.all.filter { bits & (1 << UInt32($0.id)) != 0 }
    }
    /// One standard deviation per colour, when the file was fused with --variance.
    var noise: [Double]? {
        let variance = ["var.R", "var.G", "var.B"].compactMap { values[$0] }
        return variance.count == 3 ? variance.map { $0.squareRoot() } : nil
    }
}

/// An image held in memory as linear floats, with rawfuse's report, from its project or a file of its own.
final class LoadedImage: @unchecked Sendable {  // Never changes after init
    enum Space { case aces, camera, unknown }

    let url: URL
    let width, height: Int
    let channels: [String]
    let space: Space
    let report: Report?
    let median, bright: Float  // Green, of what is not black; bright is the 90th percentile
    let peak: Float  // The brightest value of any colour
    private let handle: OpaquePointer

    /// RGBA floats, row by row from the top.
    var pixels: UnsafePointer<Float> { rf_image_pixels(handle) }
    var flags: UnsafePointer<UInt32>? { rf_image_flags(handle) }

    init(url: URL) throws {
        self.url = url
        handle = try bridged { rf_image_open(url.path, $0, $1) }
        width = Int(rf_image_width(handle))
        height = Int(rf_image_height(handle))
        channels = (0..<rf_image_channels(handle)).map { [handle] in String(cString: rf_image_channel(handle, $0)) }
        let attribute = { [handle] (name: String) in rf_image_attribute(handle, name).map { String(cString: $0) } }
        let named = attribute("rawfuse:report").map { url.deletingLastPathComponent().appending(path: $0) }
        let report = ([named].compactMap { $0 } + FuseSetup.projects(beside: url).prefix(1) + [FuseSetup.oldReport(of: url)]).lazy.compactMap { Report(url: $0, of: url) }.first
        self.report = report?.width == width && report?.height == height ? report : nil
        space = switch attribute("rawfuse:space") ?? self.report?.space {
        case "aces-ap0": .aces
        case "camera": .camera
        default: .unknown
        }
        (median, bright) = Self.levels(rf_image_pixels(handle), count: width * height)
        peak = Self.peak(rf_image_pixels(handle), count: width * height)
    }

    deinit { rf_image_free(handle) }

    /// The photos it was made of, or the file itself when that is not known.
    var sources: [String] {
        guard let report, !report.inputs.isEmpty else { return [url.path] }
        let folder = URL(filePath: report.workingDirectory ?? "/", directoryHint: .isDirectory)
        return report.inputs.map { ProjectPath.url($0.path, in: folder).standardizedFileURL.path }
    }

    private static func peak(_ pixels: UnsafePointer<Float>, count: Int) -> Float {
        let parts = 64
        return [Float](unsafeUninitializedCapacity: parts) { peaks, used in
            let peaks = UncheckedPeaks(first: peaks.baseAddress!), pixels = UncheckedPixels(first: pixels)
            DispatchQueue.concurrentPerform(iterations: parts) { part in
                var peak: Float = 0
                for i in count * part / parts..<count * (part + 1) / parts { for c in 0..<3 {
                    let value = pixels.first[4 * i + c]
                    if value > peak && value < .infinity { peak = value }
                } }
                (peaks.first + part).initialize(to: peak)
            }
            used = parts
        }.max()!
    }

    // Each part reads its own pixels and writes its own peak.
    private struct UncheckedPeaks: @unchecked Sendable { let first: UnsafeMutablePointer<Float> }
    private struct UncheckedPixels: @unchecked Sendable { let first: UnsafePointer<Float> }

    private static func levels(_ pixels: UnsafePointer<Float>, count: Int) -> (Float, Float) {
        var sample = stride(from: 0, to: count, by: max(1, count / 200_003)).map { pixels[4 * $0 + 1] }.filter { $0 > 0 && $0.isFinite }
        sample.sort()
        guard !sample.isEmpty else { return (0, 0) }
        // The noise outside a fisheye's circle is not part of the scene: leave out what
        // is far below the bright end.
        let dark = sample[sample.count * 95 / 100] / 1000
        let scene = sample[(sample.firstIndex { $0 >= dark } ?? 0)...]
        return (scene[scene.startIndex + scene.count / 2], scene[scene.startIndex + scene.count * 9 / 10])
    }

    /// Stops that put the median at middle grey, less when that would clip much of the image.
    var suggestedExposure: Float {
        guard median > 0 else { return 0 }
        let stops = min(log2(0.18 / median), log2(1.0 / bright))
        return (stops * 10).rounded() / 10
    }

    /// The stops to choose from: down to where even the sun is grey instead of white.
    var exposures: ClosedRange<Float> { Self.exposures(suggested: suggestedExposure, peak: peak) }
    static func exposures(suggested: Float, peak: Float) -> ClosedRange<Float> {
        min(-12, suggested - 4, peak > 0 ? (-log2(peak) - 2).rounded(.down) : 0)...max(12, suggested + 4)
    }

    /// From the image's colours to linear Rec.709, the screen's extended range colour space.
    var toScreen: simd_float3x3 {
        switch space {
        case .aces: return Self.ap0ToRec709
        case .camera:
            // Only white balanced: recognizable, not colour accurate.
            guard let wb = report?.whiteBalance?.multipliers, wb.count == 3 else { return matrix_identity_float3x3 }
            return simd_float3x3(diagonal: SIMD3(Float(wb[0]), Float(wb[1]), Float(wb[2])))
        case .unknown: return matrix_identity_float3x3
        }
    }

    // AP0 (white near D60) to linear Rec.709 (D65), Bradford adapted.
    static let ap0ToRec709 = simd_float3x3(rows: [
        SIMD3(2.52168618674388, -1.13413098823972, -0.387555198504164),
        SIMD3(-0.276479914229922, 1.37271908766826, -0.096239173438334),
        SIMD3(-0.0153780649660342, -0.152975335867399, 1.16835340083343)])

    func contains(row: Int, col: Int) -> Bool { row >= 0 && col >= 0 && row < height && col < width }

    func rgb(row: Int, col: Int) -> SIMD3<Float> {
        let p = pixels + 4 * (row * width + col)
        return SIMD3(p[0], p[1], p[2])
    }

    func read(row: Int, col: Int) throws -> PixelReading {
        var values = [Double](repeating: 0, count: channels.count)
        _ = try bridged { rf_image_read_pixel(handle, Int32(row), Int32(col), &values, $0, $1) ? true : nil }
        return PixelReading(row: row, col: col, values: Dictionary(zip(channels, values)) { first, _ in first })
    }
}
