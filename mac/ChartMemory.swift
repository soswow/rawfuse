import CoreGraphics
import Foundation

/// The colour charts marked so far. A chart belongs to the photos it was marked in, so it
/// is still marked when they are fused again or looked at one by one.
struct ChartMemory: Codable, Equatable {
    struct Mark: Codable, Equatable {
        let photos: [String]
        let width, height: Int
        var kind: String
        var patches: String?  // The file of the user's own patches
        var corners: [CGPoint]
        var bend: CGPoint?  // None if the chart is not bowed
        var box: Double?    // Percent of the distance between patches. None for the usual size

        func isIn(_ others: [String]) -> Bool { !Set(photos).isDisjoint(with: others) }

        /// As a brackets file has it. Corners are row and column, as `colorchecker.py` takes them.
        func json(in folder: URL?) -> [String: Any] {
            func round(_ x: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), x)) }
            var result: [String: Any] = ["type": kind, "width": width, "height": height, "corners": corners.map { [round($0.y), round($0.x)] }]
            if let bend { result["bend"] = [round(bend.y), round(bend.x)] }
            if let box { result["box"] = round(box) }
            if let patches { result["patches"] = folder.map { ProjectPath.relative(patches, to: $0) } ?? patches }
            return result
        }
    }
    private(set) var marks: [Mark] = []  // Latest first
    var kind: String?  // Last chosen

    func mark(in photos: [String], _ width: Int, _ height: Int) -> Mark? { marks.first { Self.isSame($0, photos, width, height) } }

    mutating func remember(_ mark: Mark) {
        forget(mark.photos, mark.width, mark.height)
        marks = Array(([mark] + marks).prefix(200))
    }

    mutating func forget(_ photos: [String], _ width: Int, _ height: Int) { marks.removeAll { Self.isSame($0, photos, width, height) } }

    private static func isSame(_ mark: Mark, _ photos: [String], _ width: Int, _ height: Int) -> Bool {
        mark.width == width && mark.height == height && !Set(mark.photos).isDisjoint(with: photos)
    }

    // MARK: In a brackets file

    private static func read(_ file: URL) -> (root: [String: Any], photos: [String])? {
        guard let data = try? Data(contentsOf: file), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let groups = root["groups"] as? [[String: Any]] else { return nil }
        let folder = file.deletingLastPathComponent()
        let photos = groups.flatMap { $0["frames"] as? [String] ?? [] }
        return (root, photos.map { ($0.hasPrefix("/") ? URL(filePath: $0) : folder.appending(path: $0)).standardizedFileURL.path })
    }

    /// The chart that a brackets file has, or nil.
    static func mark(in file: URL) -> Mark? { read(file).flatMap { mark($0.root, $0.photos, file) } }

    private static func mark(_ root: [String: Any], _ photos: [String], _ file: URL) -> Mark? {
        guard let chart = root["chart"] as? [String: Any], let kind = chart["type"] as? String,
              let width = chart["width"] as? Int, let height = chart["height"] as? Int, let corners = chart["corners"] as? [[Double]],
              corners.count == 4, corners.allSatisfy({ $0.count == 2 }) else { return nil }
        let folder = file.deletingLastPathComponent()
        let patches = (chart["patches"] as? String).map { $0.hasPrefix("/") ? $0 : folder.appending(path: $0).path }
        let bend = (chart["bend"] as? [Double]).flatMap { $0.count == 2 ? CGPoint(x: $0[1], y: $0[0]) : nil }
        let box = (chart["box"] as? Double).flatMap { ChartGrid.boxSizes.contains($0) ? $0 : nil }
        return Mark(photos: photos, width: width, height: height, kind: kind, patches: patches, corners: corners.map { CGPoint(x: $0[1], y: $0[0]) }, bend: bend, box: box)
    }

    /// Kept in the app's preferences.
    static var saved: ChartMemory {
        get { UserDefaults.standard.data(forKey: "charts").flatMap { try? JSONDecoder().decode(ChartMemory.self, from: $0) } ?? ChartMemory() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "charts") }
    }
}
