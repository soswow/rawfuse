import AppKit
import SwiftUI

/// The image view: Metal below, marks and outlines above.
struct Canvas: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> CanvasView {
        let view = CanvasView(model: model)
        model.canvas = view
        return view
    }

    // Reading the model here makes SwiftUI call this again when any of it changes.
    func updateNSView(_ view: CanvasView, context: Context) {
        _ = (model.view, model.panel, model.maskVersion, model.pixel, model.colour.corners, model.colour.result?.patches.count, model.brush, model.brushSize)
        view.redraw()
        view.window?.invalidateCursorRects(for: view)
        view.window?.isDocumentEdited = model.isEdited
    }
}

@MainActor final class CanvasView: NSView {
    private let model: AppModel
    private let metal = CAMetalLayer()
    fileprivate let marks: Marks
    private(set) var hover: CGPoint?  // In this view
    /// Where the pointer is on the image, for the status bar.
    let pointer = Pointer()
    private var drag: Drag?
    private var drawPending = false
    private var fitted = true         // Keep the whole image in view while resizing

    @Observable final class Pointer {
        var row = -1
        var col = -1
        var isInside = false
    }
    private struct Drag { let start: CGPoint; let centre: SIMD2<Float>; let paints: Bool; var last: CGPoint; var points: [CGPoint]; var moved = false }
    /// While Space is held, a mask tool moves the image instead of painting.
    private var isSpaceDown = false { didSet { if isSpaceDown != oldValue { updateCursor(); marks.needsDisplay = true } } }
    private var keyMonitor: Any?

    init(model: AppModel) {
        self.model = model
        marks = Marks()
        super.init(frame: .zero)
        wantsLayer = true
        if case .success(let renderer) = model.renderer { metal.device = renderer.device }
        metal.pixelFormat = Renderer.format
        metal.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        metal.presentsWithTransaction = true
        marks.canvas = self
        marks.autoresizingMask = [.width, .height]
        addSubview(marks)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Image. Drag to move, pinch to zoom, click a pixel to read it.")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { metal }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        guard let window else { return }
        Stacks.shared.attach(model, to: window)
        // Wherever the focus is: after a click in the panel the image does not get the keys.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] in self?.holdsSpace($0) == true ? nil : $0 }
        NotificationCenter.default.addObserver(self, selector: #selector(releaseSpace), name: NSWindow.didResignKeyNotification, object: window)
    }

    /// Takes the space bar while a mask is painted. False leaves the key to others.
    private func holdsSpace(_ event: NSEvent) -> Bool {
        guard event.keyCode == 49 else { return false }
        if event.type == .keyUp { defer { isSpaceDown = false }; return isSpaceDown }
        if isSpaceDown { return true }  // The key repeats
        guard event.window === window, model.panel == .masks, model.mask != nil, hover != nil || drag != nil, !(window?.firstResponder is NSText),
              event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        isSpaceDown = true
        return true
    }
    @objc private func releaseSpace() { isSpaceDown = false }  // Its keyUp goes elsewhere

    // MARK: Drawing

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// Draws once, however often this is called before the run loop turns. A Metal layer
    /// gets no updateLayer() from AppKit.
    func redraw() {
        marks.needsDisplay = true
        guard !drawPending else { return }
        drawPending = true
        DispatchQueue.main.async { [self] in
            drawPending = false
            draw()
        }
    }

    private func draw() {
        guard case .success(let renderer) = model.renderer, bounds.width >= 1, bounds.height >= 1 else { return }
        metal.contentsScale = scale
        metal.drawableSize = convertToBacking(bounds.size)
        metal.wantsExtendedDynamicRangeContent = model.view.highDynamicRange
        var state = model.view
        state.showMask = model.panel == .masks
        if let drawable = metal.nextDrawable() { renderer.draw(state, into: drawable.texture, present: drawable) }
    }

    override func layout() {
        super.layout()
        marks.frame = bounds
        if fitted { fit() }
        draw()  // Now, so that the image keeps up while the window is resized
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if fitted { fit() }
        redraw()
    }

    // MARK: Moving

    func toImage(_ p: CGPoint) -> CGPoint {
        let s = scale / CGFloat(model.view.zoom), c = model.view.centre
        return CGPoint(x: CGFloat(c.x) + (p.x - bounds.midX) * s, y: CGFloat(c.y) + (p.y - bounds.midY) * s)
    }

    func toView(_ p: CGPoint) -> CGPoint {
        let s = CGFloat(model.view.zoom) / scale, c = model.view.centre
        return CGPoint(x: bounds.midX + (p.x - CGFloat(c.x)) * s, y: bounds.midY + (p.y - CGFloat(c.y)) * s)
    }

    func fit() {
        guard let image = model.image, bounds.width > 0, bounds.height > 0 else { return }
        fitted = true
        var view = model.view
        view.centre = SIMD2(Float(image.width) / 2, Float(image.height) / 2)
        view.zoom = Float(min(bounds.width * scale / CGFloat(image.width), bounds.height * scale / CGFloat(image.height)))
        if view != model.view { model.view = view }
    }

    func zoom(by factor: CGFloat, at point: CGPoint? = nil) { zoom(to: CGFloat(model.view.zoom) * factor, at: point) }

    func zoom(to zoom: CGFloat, at point: CGPoint? = nil) {
        guard model.image != nil else { return }
        let point = point ?? CGPoint(x: bounds.midX, y: bounds.midY), before = toImage(point)
        fitted = false
        var view = model.view
        view.zoom = Float(min(64, max(0.02, zoom)))
        let s = scale / CGFloat(view.zoom)
        view.centre = SIMD2(Float(before.x - (point.x - bounds.midX) * s), Float(before.y - (point.y - bounds.midY) * s))
        model.view = view
    }

    private func move(by d: CGSize) {
        guard let image = model.image else { return }
        fitted = false
        let s = scale / CGFloat(model.view.zoom), c = model.view.centre
        model.view.centre = SIMD2(min(Float(image.width), max(0, c.x - Float(d.width * s))), min(Float(image.height), max(0, c.y - Float(d.height * s))))
    }

    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // A trackpad moves the image; a mouse wheel, or ⌘ with either, zooms.
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
            move(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
        } else {
            zoom(by: exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)), at: point)
        }
        track(point)
    }

    override func magnify(with event: NSEvent) { zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil)) }
    override func smartMagnify(with event: NSEvent) { if fitted { zoom(to: 1, at: convert(event.locationInWindow, from: nil)) } else { fit() } }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = 60
        switch event.specialKey {
        case .leftArrow: move(by: CGSize(width: step, height: 0))
        case .rightArrow: move(by: CGSize(width: -step, height: 0))
        case .upArrow: move(by: CGSize(width: 0, height: step))
        case .downArrow: move(by: CGSize(width: 0, height: -step))
        default: super.keyDown(with: event)
        }
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func resetCursorRects() {
        guard model.image != nil else { return }
        addCursorRect(bounds, cursor: cursor)
    }
    private var cursor: NSCursor { isSpaceDown ? drag == nil ? .openHand : .closedHand : model.panel == .fuse ? .openHand : .crosshair }
    private func updateCursor() {
        window?.invalidateCursorRects(for: self)
        if hover != nil || drag != nil { cursor.set() }  // Also in the middle of a drag
    }

    private func track(_ p: CGPoint?) {
        hover = p
        if let p, let image = model.image {
            let at = toImage(p)
            pointer.row = Int(at.y.rounded(.down))
            pointer.col = Int(at.x.rounded(.down))
            pointer.isInside = image.contains(row: pointer.row, col: pointer.col)
        } else { pointer.isInside = false }
        if model.panel == .masks { marks.needsDisplay = true }
    }

    override func mouseMoved(with event: NSEvent) { track(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { track(nil) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard model.image != nil else { return }
        let p = convert(event.locationInWindow, from: nil), at = toImage(p)
        let paints = model.panel == .masks && model.mask != nil && !isSpaceDown && !event.modifierFlags.contains(.shift)
        drag = Drag(start: p, centre: model.view.centre, paints: paints, last: p, points: [at])
        if isSpaceDown { updateCursor() }
        if paints, let mask = model.mask {
            mask.begin()
            if model.brush.tool == .brush { mask.stroke(from: at, to: at, size: model.brushSize, erase: model.brush.erase) }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil), at = toImage(p)
        track(p)
        guard var drag else { return }
        if hypot(p.x - drag.start.x, p.y - drag.start.y) > 3 { drag.moved = true }
        if drag.paints && isSpaceDown {
            move(by: CGSize(width: p.x - drag.last.x, height: p.y - drag.last.y))
            if model.brush.tool == .brush { drag.points = [toImage(p)] }  // The stroke goes on from here
            track(p)
        } else if drag.paints {
            switch model.brush.tool {
            case .brush:
                model.mask?.stroke(from: drag.points[0], to: at, size: model.brushSize, erase: model.brush.erase)
                drag.points = [at]
            case .lasso: drag.points.append(at)
            case .ellipse, .rectangle: drag.points = [drag.points[0], at]
            }
            marks.outline = model.brush.tool == .brush ? [] : drag.points
        } else if drag.moved {
            fitted = false
            let s = Float(scale) / model.view.zoom
            model.view.centre = drag.centre - SIMD2(Float(p.x - drag.start.x), Float(p.y - drag.start.y)) * s
        }
        drag.last = p
        self.drag = drag
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag else { return }
        self.drag = nil
        if isSpaceDown { updateCursor() }
        marks.outline = []
        if drag.paints, let mask = model.mask {
            if model.brush.tool != .brush { mask.shape(model.brush.tool, drag.points, erase: model.brush.erase) }
            mask.end(model.brush.erase ? "Erase" : "Paint", undoManager)
        } else if !drag.moved, let image = model.image {
            let at = drag.points[0]
            guard image.contains(row: Int(at.y.rounded(.down)), col: Int(at.x.rounded(.down))) else { return }
            switch model.panel {
            case .colour where model.colour.corners.count < 4:
                model.colour.corners.append(at)
                model.colour.result = nil
            case .inspect: model.pick(row: Int(at.y), col: Int(at.x))
            default: break
            }
        }
    }

    /// Crosses, boxes and outlines drawn over the image.
    @MainActor fileprivate final class Marks: NSView {
        weak var canvas: CanvasView?
        var outline: [CGPoint] = [] { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let canvas, canvas.model.image != nil else { return }
            let model = canvas.model
            switch model.panel {
            case .fuse: break
            case .inspect:
                if let p = model.pixel { cross(CGPoint(x: Double(p.col) + 0.5, y: Double(p.row) + 0.5), nil) }
            case .colour:
                for (i, corner) in model.colour.corners.enumerated() { cross(corner, "\(i + 1)") }
                for patch in model.colour.result?.patches ?? [] where patch.box.count == 4 {
                    let a = canvas.toView(CGPoint(x: patch.box[1], y: patch.box[0])), b = canvas.toView(CGPoint(x: patch.box[3], y: patch.box[2]))
                    stroke(NSBezierPath(rect: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)))
                }
            case .masks:
                guard model.mask != nil else { return }
                if let path = outlinePath(model.brush.tool, canvas) { stroke(path) }
                else if model.brush.tool == .brush, !canvas.isSpaceDown, let p = canvas.hover {
                    let r = model.brushSize / 2 * CGFloat(model.view.zoom) / canvas.scale
                    stroke(NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)))
                }
            }
        }

        private func outlinePath(_ tool: Mask.Tool, _ canvas: CanvasView) -> NSBezierPath? {
            guard outline.count > 1 else { return nil }
            let points = outline.map(canvas.toView), a = points[0], b = points[points.count - 1]
            let box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            switch tool {
            case .rectangle: return NSBezierPath(rect: box)
            case .ellipse: return NSBezierPath(ovalIn: box)
            case .lasso, .brush:
                let path = NSBezierPath()
                path.move(to: a)
                points.dropFirst().forEach(path.line)
                path.close()
                return path
            }
        }

        private func cross(_ at: CGPoint, _ label: String?) {
            guard let canvas else { return }
            let p = canvas.toView(at), path = NSBezierPath(ovalIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
            for (dx, dy) in [(-12.0, 0.0), (12, 0), (0, -12), (0, 12)] {
                path.move(to: CGPoint(x: p.x + dx, y: p.y + dy))
                path.line(to: CGPoint(x: p.x + dx / 3, y: p.y + dy / 3))
            }
            stroke(path)
            label?.draw(at: CGPoint(x: p.x + 12, y: p.y - 20), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.white, .strokeColor: NSColor.black, .strokeWidth: -3])
        }

        /// White on black, to show on any image.
        private func stroke(_ path: NSBezierPath) {
            NSColor.black.withAlphaComponent(0.7).setStroke()
            path.lineWidth = 3
            path.stroke()
            NSColor.white.setStroke()
            path.lineWidth = 1.25
            path.stroke()
        }
    }
}
