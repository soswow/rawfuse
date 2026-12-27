import Foundation

/// A mask being painted: one byte per pixel, 0 or 255. Coordinates are image pixels
/// with pixel centres at .5.
final class Mask {
    enum Tool: String, CaseIterable { case brush, lasso, ellipse, rectangle }
    struct Region: Equatable { var x0, y0, x1, y1: Int; var isEmpty: Bool { x1 <= x0 || y1 <= y0 } }

    let width, height: Int
    private(set) var data: [UInt8]
    private(set) var selected = 0
    var url: URL?
    var isSaved = true
    private(set) var isOwnFile = false  // Written from this mask, not only read into it
    /// Told what to redraw after each change.
    var changed: ((Region) -> Void)?
    /// Told when an edit, undo or redo is complete.
    var finished: (() -> Void)?
    private var before: [UInt8]?

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        data = [UInt8](repeating: 0, count: width * height)
    }

    /// Reads a mask. One in the sensor's rows and columns, as older versions saved them, is
    /// turned like the image it is for.
    init(url: URL, turned: Report.Orientation? = nil) throws {
        var w: Int32 = 0, h: Int32 = 0
        let bytes = try bridged { rf_mask_read(url.path, &w, &h, $0, $1) }
        defer { rf_mask_free(bytes) }
        let read = UnsafeBufferPointer(start: bytes, count: Int(w) * Int(h))
        if let turned, turned.exif > 4, Int(w) == turned.sensorWidth, Int(h) == turned.sensorHeight, w != h {
            let (across, down) = (Int(h), Int(w))
            (width, height) = (across, down)
            data = [UInt8](unsafeUninitializedCapacity: read.count) { data, count in
                for row in 0..<down { for col in 0..<across { data[row * across + col] = read[turned.sensorIndex(row: row, col: col)] } }
                count = read.count
            }
        } else {
            (width, height) = (Int(w), Int(h))
            data = Array(read)
        }
        self.url = url
        count()
    }

    /// Where a plain Save writes: the file it was read from or last saved to. Masks are
    /// written as PNG, so one of another format needs a new name.
    var saveURL: URL? { url?.pathExtension.lowercased() == "png" ? url : nil }

    func write(to url: URL) throws {
        _ = try bridged { message, size in rf_mask_write(url.path, Int32(width), Int32(height), data, message, size) ? true : nil }
        self.url = url
        (isSaved, isOwnFile) = (true, true)
    }

    private func count() { selected = data.withUnsafeBufferPointer { $0.reduce(0) { $0 + Int($1 & 1) } } }

    // MARK: Undo

    /// Rows as they were before an edit, compressed.
    private struct Rows { let top: Int; let bytes: NSData; let count: Int }

    private func rows(_ source: [UInt8], _ top: Int, _ bottom: Int) -> Rows {
        let part = source[top * width..<bottom * width].withUnsafeBytes { NSData(bytes: $0.baseAddress, length: $0.count) }
        return Rows(top: top, bytes: (try? part.compressed(using: .lz4)) ?? part, count: part.length)
    }

    func begin() { before = data }

    /// Ends an edit and registers how to undo it.
    func end(_ name: String, _ undo: UndoManager?) {
        guard let old = before else { return }
        before = nil
        let changed = (0..<height).filter { y in
            old.withUnsafeBytes { a in data.withUnsafeBytes { b in memcmp(a.baseAddress! + y * width, b.baseAddress! + y * width, width) != 0 } }
        }
        guard let top = changed.first, let bottom = changed.last else { return }
        register(rows(old, top, bottom + 1), name, undo)
        finish()
    }

    private func register(_ rows: Rows, _ name: String, _ undo: UndoManager?) {
        undo?.registerUndo(withTarget: self) { [weak undo] mask in mask.restore(rows, name, undo) }
        undo?.setActionName(name)
    }

    private func restore(_ old: Rows, _ name: String, _ undo: UndoManager?) {
        let bottom = old.top + old.count / width
        register(rows(data, old.top, bottom), name, undo)  // Undoing an undo is a redo
        let bytes = old.bytes.length == old.count ? old.bytes : (try? old.bytes.decompressed(using: .lz4)) ?? old.bytes
        guard bytes.length == old.count else { return }
        data.replaceSubrange(old.top * width..<bottom * width, with: UnsafeRawBufferPointer(start: bytes.bytes, count: bytes.length))
        finish()
        changed?(Region(x0: 0, y0: old.top, x1: width, y1: bottom))
    }

    private func finish() {
        isSaved = false
        count()
        finished?()
    }

    // MARK: Drawing

    func fillAll(_ change: (UInt8) -> UInt8) {
        let table = (0...255).map { change(UInt8($0)) }
        data.withUnsafeMutableBufferPointer { for i in $0.indices { $0[i] = table[Int($0[i])] } }
        changed?(Region(x0: 0, y0: 0, x1: width, y1: height))
    }

    /// Sets, in each row, the pixels whose centres lie between the given bounds.
    private func fill(_ y0: Double, _ y1: Double, _ value: UInt8, spans: (Double) -> [(Double, Double)]) {
        let top = Int(max(0, y0.rounded(.down))), bottom = Int(min(Double(height), y1.rounded(.up)))
        var region = Region(x0: width, y0: top, x1: 0, y1: bottom)
        data.withUnsafeMutableBufferPointer { data in
            for y in stride(from: top, to: bottom, by: 1) {
                for (left, right) in spans(Double(y) + 0.5) {
                    let from = Int(max(0, (left - 0.5).rounded(.up))), to = Int(min(Double(width) - 1, (right - 0.5).rounded(.down)))
                    guard from <= to else { continue }
                    for x in from...to { data[y * width + x] = value }
                    region.x0 = min(region.x0, from)
                    region.x1 = max(region.x1, to + 1)
                }
            }
        }
        if !region.isEmpty { changed?(region) }
    }

    /// A round brush moved from `a` to `b`.
    func stroke(from a: CGPoint, to b: CGPoint, size: Double, erase: Bool) {
        let r = max(0.5, size / 2), dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
        fill(min(a.y, b.y) - r, max(a.y, b.y) + r, erase ? 0 : 255) { y in
            // The row's part of both end circles and of the band between them. The shape
            // is convex, so the outermost points bound it.
            var left = Double.infinity, right = -Double.infinity
            for c in [a, b] where abs(y - c.y) <= r {
                let half = (r * r - (y - c.y) * (y - c.y)).squareRoot()
                left = min(left, c.x - half)
                right = max(right, c.x + half)
            }
            if length > 0 {
                let nx = -dy / length * r, ny = dx / length * r
                let corners = [CGPoint(x: a.x + nx, y: a.y + ny), CGPoint(x: b.x + nx, y: b.y + ny), CGPoint(x: b.x - nx, y: b.y - ny), CGPoint(x: a.x - nx, y: a.y - ny)]
                for x in Self.crossings(corners, y) { left = min(left, x); right = max(right, x) }
            }
            return left <= right ? [(left, right)] : []
        }
    }

    /// A closed shape through the dragged points; two points span a rectangle or ellipse.
    func shape(_ tool: Tool, _ points: [CGPoint], erase: Bool) {
        guard let a = points.first, let b = points.last, points.count > 1 else { return }
        let value: UInt8 = erase ? 0 : 255
        let x0 = min(a.x, b.x), x1 = max(a.x, b.x), y0 = min(a.y, b.y), y1 = max(a.y, b.y)
        switch tool {
        case .rectangle:
            fill(y0, y1, value) { $0 >= y0 && $0 <= y1 ? [(x0, x1)] : [] }
        case .ellipse:
            let cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, rx = (x1 - x0) / 2, ry = max((y1 - y0) / 2, 1e-9)
            fill(y0, y1, value) { y in
                let inside = 1 - (y - cy) * (y - cy) / (ry * ry)
                return inside >= 0 ? [(cx - rx * inside.squareRoot(), cx + rx * inside.squareRoot())] : []
            }
        case .lasso, .brush:  // Even-odd rule
            let rows = points.map { Double($0.y) }
            fill(rows.min()!, rows.max()!, value) { y -> [(Double, Double)] in
                let cuts: [Double] = Self.crossings(points, y).sorted()
                return stride(from: 0, to: cuts.count - 1, by: 2).map { (i: Int) -> (Double, Double) in (cuts[i], cuts[i + 1]) }
            }
        }
    }

    private static func crossings(_ points: [CGPoint], _ y: Double) -> [Double] {
        var result: [Double] = []
        for (i, p) in points.enumerated() {
            let q = points[(i + 1) % points.count]
            if (p.y <= y) != (q.y <= y) { result.append(p.x + (y - p.y) / (q.y - p.y) * (q.x - p.x)) }
        }
        return result
    }
}
