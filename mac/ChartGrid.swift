import CoreGraphics
import Foundation

/// Where the patches of a marked chart are, by the same rule as `patch_outlines` in `colorchecker.py`:
/// perspective through the four corners, and the bow of a fisheye lens between them.
struct ChartGrid {
    struct Size: Equatable { let rows, cols: Int }
    static let boxSizes = 10.0...80.0, usualBoxSize = 40.0
    let size: Size
    let bend: CGPoint
    let boxSize: Double  // The sides of a box, in percent of the distance between patches
    private let origin, right, down: CGPoint, g, h: Double  // The perspective of a unit square
    private var width = 0.0, height = 0.0                   // Squared, across the middle

    /// Corners are top left, top right, bottom right and bottom left. Nil if they form no quadrilateral.
    init?(_ corners: [CGPoint], _ size: Size, bend: CGPoint, boxSize: Double = usualBoxSize) {
        guard corners.count == 4, size.rows > 1, size.cols > 1 else { return nil }
        let (a, b, c, d) = (corners[0], corners[1], corners[2], corners[3])
        func cross(_ p: CGPoint, _ q: CGPoint) -> Double { p.x * q.y - p.y * q.x }
        let e = CGPoint(x: b.x - c.x, y: b.y - c.y), f = CGPoint(x: d.x - c.x, y: d.y - c.y)
        let s = CGPoint(x: a.x - b.x + c.x - d.x, y: a.y - b.y + c.y - d.y), area = cross(e, f)
        guard abs(area) > 1e-9 else { return nil }
        (self.size, self.bend, self.boxSize, origin) = (size, bend, boxSize, a)
        g = cross(s, f) / area
        h = cross(e, s) / area
        // As in patch_outlines, the perspective denominator must stay positive
        // over all the boxes, including their edges beyond the corner centres.
        let du = boxSize / 200 / Double(size.cols - 1), dv = boxSize / 200 / Double(size.rows - 1)
        guard 1 + min(-du * g, (1 + du) * g) + min(-dv * h, (1 + dv) * h) > 1e-9 else { return nil }
        right = CGPoint(x: b.x - a.x + g * b.x, y: b.y - a.y + g * b.y)
        down = CGPoint(x: d.x - a.x + h * d.x, y: d.y - a.y + h * d.y)
        func squared(_ p: CGPoint, _ q: CGPoint) -> Double { (p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y) }
        width = squared(flat(0, 0.5), flat(1, 0.5))
        height = squared(flat(0.5, 0), flat(0.5, 1))
        guard width + height > 0, (width + height).isFinite else { return nil }
    }

    private func flat(_ u: Double, _ v: Double) -> CGPoint {
        let w = g * u + h * v + 1
        return CGPoint(x: (right.x * u + down.x * v + origin.x) / w, y: (right.y * u + down.y * v + origin.y) / w)
    }
    /// A place on the chart, from 0 to 1 between the corner patches.
    private func at(_ u: Double, _ v: Double) -> CGPoint {
        let p = flat(u, v), away = (width * pow(2 * u - 1, 2) + height * pow(2 * v - 1, 2)) / (width + height)
        return CGPoint(x: p.x + (1 - away) * bend.x, y: p.y + (1 - away) * bend.y)
    }
    var middle: CGPoint { at(0.5, 0.5) }

    /// The corners of the measured box in every patch, row by row. It is turned and distorted like the patch.
    var outlines: [[CGPoint]] {
        let du = 1 / Double(size.cols - 1), dv = 1 / Double(size.rows - 1), d = boxSize / 200
        return (0..<size.rows).flatMap { row in
            (0..<size.cols).compactMap { col in
                let outline = [(-d, -d), (d, -d), (d, d), (-d, d)].map { at((Double(col) + $0.0) * du, (Double(row) + $0.1) * dv) }
                return outline.allSatisfy { abs($0.x) < 1e9 && abs($0.y) < 1e9 } ? outline : nil
            }
        }
    }

    /// The rows and columns of patches in a file of measured reflectances.
    static func size(of file: URL) -> Size? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map(fields)
        guard let names = lines.first?.map({ $0.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF} ")) }),
              let row = names.firstIndex(of: "chart_row"), let col = names.firstIndex(of: "chart_col") else { return nil }
        func last(_ column: Int) -> Int? { lines.dropFirst().compactMap { column < $0.count ? Int($0[column].trimmingCharacters(in: .whitespaces)) : nil }.max() }
        guard let rows = last(row), let cols = last(col), (1..<100).contains(rows), (1..<100).contains(cols) else { return nil }
        return Size(rows: rows + 1, cols: cols + 1)
    }
    /// Commas inside quotes belong to a name.
    private static func fields(_ line: Substring) -> [String] {
        var fields = [""], quoted = false
        for c in line {
            if c == "\"" { quoted.toggle() } else if c == "," && !quoted { fields.append("") } else { fields[fields.count - 1].append(c) }
        }
        return fields
    }
}
