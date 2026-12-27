import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum Panel: String, CaseIterable, Identifiable {
    case fuse = "Fuse", inspect = "Inspect", masks = "Masks", colour = "Colour check"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .fuse: "square.3.layers.3d.down.right"
        case .inspect: "eyedropper"
        case .masks: "paintbrush.pointed"
        case .colour: "swatchpalette"
        }
    }
}

struct Brush: Equatable {
    var tool = Mask.Tool.brush
    var erase = false
    var size = 80.0  // Image pixels
}

struct ColourSetup {
    enum Light: String, CaseIterable { case image, named, file }
    enum Chart: String, CaseIterable {
        case classic, spydercheckr24, file
        var name: String {
            switch self {
            case .classic: "ColorChecker Classic"
            case .spydercheckr24: "SpyderCheckr 24"
            case .file: "My measured patches"
            }
        }
        /// The corner patches to click, in order.
        var corners: [String] {
            switch self {
            case .classic: ["brown patch (top left)", "blue-green patch (top right)", "black patch (bottom right)", "white patch (bottom left)"]
            case .spydercheckr24: ["white patch (top left)", "blue-green patch (top right, by the logo)", "brown patch (bottom right)", "black patch (bottom left)"]
            case .file: ["top left patch", "top right patch", "bottom right patch", "bottom left patch"]
            }
        }
    }
    var corners: [CGPoint] = []  // Image x, y: top left, top right, bottom right, bottom left
    var kind = Chart.classic
    var chart: URL?              // Measured reflectances, for Chart.file
    var light = Light.image
    var lightName = "", lightRow = "1", lux = ""
    var lightFile: URL?
    var result: ColourResult?
    var measuring = false
}

/// A running or finished fuse.
@Observable final class Job {
    enum State: Equatable { case waiting, running, stopping, cancelled, failed, done }
    let output: URL
    let isPreview: Bool
    var state: State
    var lines: [String] = []
    @ObservationIgnored let tool = Tool()

    init(output: URL, isPreview: Bool) {
        self.output = output
        self.isPreview = isPreview
        state = isPreview ? .running : .waiting
    }
    var isActive: Bool { [.waiting, .running, .stopping].contains(state) }
    var canStop: Bool { state == .waiting || state == .running }
}

/// One window: a stack of photos, the image shown and what is done with it.
@MainActor @Observable final class AppModel {
    var panel = Panel.fuse
    var fuse = FuseSetup()
    var job: Job?
    var error: String?

    private(set) var image: LoadedImage?
    private(set) var opening: String?
    var view = ViewState()
    var pixel: PixelReading?
    var explanation: Explanation?
    var explaining = false

    private(set) var mask: Mask?
    private(set) var maskVersion = 0  // Counts edits, for what shows the mask's state
    var brush = Brush()
    var colour = ColourSetup()

    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var closeGuard: CloseGuard?  // A window does not keep its delegate
    @ObservationIgnored weak var canvas: CanvasView?
    @ObservationIgnored let renderer = Result { try Renderer() }
    @ObservationIgnored private var replaceAllowed: URL?  // Confirmed in the save dialog
    @ObservationIgnored private var previews = 0
    var lookedAt: Bracket.ID?  // The bracket of the photo last looked at, likely the one to mask
    @ObservationIgnored private var waiting: URL?  // To open once the current image is open
    private var fused: [String]?  // The recipe of the last finished fuse
    @ObservationIgnored private var helpers: [Tool] = []  // Other running programs
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored let scratch: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "rawfuse-app-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Shows the error of a failed action.
    func attempt(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }

    /// Nothing was put into this window yet.
    var isEmpty: Bool { image == nil && opening == nil && fuse.photoCount == 0 && job?.isActive != true }

    private var showsPreview: Bool { image?.url.path.hasPrefix(scratch.path) == true }

    var title: String {
        if let job, job.isActive, !job.isPreview {
            return (job.state == .waiting ? "Waiting: " : "Fusing ") + job.output.deletingPathExtension().lastPathComponent
        }
        if let image, !showsPreview { return image.url.lastPathComponent }
        return fuse.photoCount == 0 ? "Rawfuse" : fuse.output?.deletingPathExtension().lastPathComponent ?? "Rawfuse"
    }

    var subtitle: String {
        guard let image else { return "" }
        let name = showsPreview ? image.url.deletingPathExtension().lastPathComponent.split(separator: " ").dropLast().joined(separator: " ") + ", " : ""
        return name + "\(image.width) × \(image.height)"
    }

    // MARK: Files

    /// Dropped files and folders, or files opened from the Finder.
    func receive(_ urls: [URL], bracket: Bracket.ID? = nil) {
        let photos = FuseSetup.rawFiles(in: urls)
        if !photos.isEmpty {
            fuse.add(photos, to: bracket)
            panel = .fuse
        } else if let image = urls.first(where: { $0.pathExtension.lowercased() == "exr" }) {
            open(image)
        } else if let setup = urls.first(where: { $0.pathExtension.lowercased() == "json" }) {
            openBrackets(setup)
        } else {
            error = "Drop raw photos (CR3, DNG, NEF, …), a folder of them, or a finished EXR."
        }
    }

    func chooseImage() {
        let dialog = NSOpenPanel()
        dialog.message = "Open a fused EXR, or look at one raw photo"
        dialog.allowedContentTypes = types(["exr"] + FuseSetup.rawExtensions.sorted())
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        if FuseSetup.isRaw(url) { preview(url) } else { open(url) }
    }

    /// Brackets, filters and masks as a fuse saved them.
    func openBrackets(_ url: URL? = nil) {
        guard let url = url ?? chooseFile("Open saved brackets. A fuse of several brackets writes them beside its result, as “….groups.json”.", ["json"]) else { return }
        attempt {
            var new = fuse
            try new.load(url)
            if fuse.photoCount > 0 && !confirm("Replace the photos in Fuse?", "The brackets of \(url.lastPathComponent) take their place. The files stay on disk.", "Replace") { return }
            (fuse, panel) = (new, .fuse)
        }
    }

    func choosePhotos(for bracket: Bracket.ID? = nil) {
        let dialog = NSOpenPanel()
        dialog.message = "Choose the raw photos of one bracket, or the folder that holds them"
        dialog.prompt = "Add"
        dialog.allowsMultipleSelection = true
        dialog.canChooseDirectories = true
        dialog.allowedContentTypes = types(FuseSetup.rawExtensions.sorted())
        guard dialog.runModal() == .OK else { return }
        let photos = FuseSetup.rawFiles(in: dialog.urls)
        if photos.isEmpty { error = "There are no raw photos in that folder." } else { fuse.add(photos, to: bracket) }
    }

    func chooseFile(_ message: String, _ extensions: [String]) -> URL? {
        let dialog = NSOpenPanel()
        dialog.message = message
        dialog.allowedContentTypes = types(extensions)
        return dialog.runModal() == .OK ? dialog.url : nil
    }

    func chooseOutput() {
        guard let url = chooseSave("Save the fused image", name: fuse.output?.lastPathComponent ?? "fused.exr", type: "exr", folder: fuse.output) else { return }
        fuse.output = url
        fuse.outputChosen = true
        replaceAllowed = url
    }

    private func chooseSave(_ message: String, name: String, type: String, folder: URL?) -> URL? {
        let dialog = NSSavePanel()
        dialog.message = message
        dialog.nameFieldStringValue = name
        dialog.allowedContentTypes = types([type])
        dialog.directoryURL = folder?.deletingLastPathComponent()
        return dialog.runModal() == .OK ? dialog.url : nil
    }

    private func types(_ extensions: [String]) -> [UTType] { extensions.compactMap { UTType(filenameExtension: $0) } }

    func confirm(_ question: String, _ detail: String, _ action: String) -> Bool {
        window?.makeKeyAndOrderFront(nil)  // The question is about this window
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = detail
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: Image

    func open(_ url: URL, then next: Panel? = .inspect) {
        guard !isClosed else { return }
        guard opening == nil else { waiting = url; return }
        opening = url.lastPathComponent
        Task {
            defer {
                opening = nil
                if let url = waiting { waiting = nil; open(url) }
            }
            do {
                let renderer = try renderer.get()
                let loaded = try await Task.detached(priority: .userInitiated) { try LoadedImage(url: url) }.value
                guard !isClosed else { return }
                let sameSize = loaded.width == image?.width && loaded.height == image?.height
                if let mask, !sameSize {
                    if !mask.isSaved && !confirm("Discard the unsaved mask?", "\(url.lastPathComponent) has another size, so the mask does not fit it.", "Discard") { return }
                    setMask(nil)
                }
                try renderer.setImage(loaded)
                try renderer.setMask(mask)
                let old = image?.url
                image = loaded
                (pixel, explanation) = (nil, nil)
                (colour.corners, colour.result) = ([], nil)
                view.exposure = loaded.suggestedExposure
                if !sameSize { canvas?.fit() }
                canvas?.redraw()
                if let next { panel = next }
                if url.path.hasPrefix(scratch.path) == false { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
                if let old, old != url, old.path.hasPrefix(scratch.path) { try? FileManager.default.removeItem(at: old) }
            } catch { self.error = error.localizedDescription }
        }
    }

    func pick(row: Int, col: Int) {
        guard let image, image.contains(row: row, col: col) else { return }
        explanation = nil
        attempt { pixel = try image.read(row: row, col: col) }
    }

    func explain() {
        guard let image, let pixel, !explaining else { return }
        explaining = true
        let tool = helper()
        Task {
            defer { explaining = false; helpers.removeAll { $0 === tool } }
            do {
                guard let result = try await Turns.shared.run(tool, { try await Explanation.run(image, row: pixel.row, col: pixel.col, scratch: scratch, tool: tool) }) else { return }
                if self.pixel == pixel && self.image === image { explanation = result }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func helper() -> Tool {
        helpers.append(Tool())
        return helpers[helpers.count - 1]
    }

    // MARK: Fusing

    var canFuse: Bool { fuse.problem == nil && job?.isActive != true }
    /// The photos and settings are not the ones last fused.
    var needsFuse: Bool { canFuse && fused != fuse.recipe }

    func startFuse() {
        fuse.nameResult()  // Another program may have taken the name since
        guard canFuse, let output = fuse.output else { return }
        guard !FuseSetup.reserved.contains(output.path) else {
            error = "Another window is making \(output.lastPathComponent). Choose another name, or wait until it is done."
            return
        }
        let existing = fuse.existing, asked = replaceAllowed == output
        if !existing.isEmpty && !asked {
            let names = existing.map(\.lastPathComponent).formatted(.list(type: .and))
            guard confirm("Replace \(names)?", "It is already in “\(output.deletingLastPathComponent().lastPathComponent)”.", "Replace") else { return }
        }
        replaceAllowed = nil
        attempt {
            if let manifest = fuse.manifest { try manifest.write(to: fuse.manifestURL(for: output), options: .atomic) }
            FuseSetup.reserved.insert(output.path)
            start(fuse.arguments(output: output, force: !existing.isEmpty), Job(output: output, isPreview: false), recipe: fuse.recipe)
        }
    }

    /// A raw photo is shown through a quick fuse of that one frame.
    func preview(_ photo: URL) {
        lookedAt = fuse.brackets.first { $0.photos.contains(photo) }?.id
        guard job?.isActive != true else { error = "Wait for this window’s fuse to finish."; return }
        previews += 1
        let output = scratch.appending(path: "\(photo.deletingPathExtension().lastPathComponent) \(previews).exr")
        start(["-o", output.path, "--aux", photo.path], Job(output: output, isPreview: true))
    }

    private func start(_ arguments: [String], _ job: Job, recipe: [String]? = nil) {
        self.job = job
        func run() async throws -> Int32 {
            if job.state == .waiting { job.state = .running }
            return try await job.tool.run(Tool.rawfuse, arguments, in: job.output.deletingLastPathComponent()) { line in
                let text = line.hasPrefix("rawfuse: ") ? String(line.dropFirst(9)) : line
                Task { @MainActor in job.lines.append(text) }
            }
        }
        Task {
            do {
                // One photo is quick, so looking at it does not wait for other windows.
                let status = job.isPreview ? try await run() : try await Turns.shared.run(job.tool, run)
                job.state = status == 0 ? .done : job.state == .stopping ? .cancelled : .failed
            } catch {
                job.lines.append(error.localizedDescription)
                job.state = .failed
            }
            if !job.isPreview {
                FuseSetup.reserved.remove(job.output.path)
                if job.state == .done { fused = recipe }
                fuse.nameResult()  // Where the next result goes
            }
            guard !isClosed else { return }
            if job.state == .done { open(job.output) } else if job.state == .failed && job.isPreview { error = job.lines.last }
            if !job.isPreview && !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        }
    }

    func cancel() {
        guard let job, job.canStop else { return }
        job.state = .stopping
        job.tool.stop()
        Turns.shared.leave(job.tool)
    }

    // MARK: Masks

    private func setMask(_ new: Mask?) {
        canvas?.undoManager?.removeAllActions()
        mask = new
        new?.changed = { [weak self, weak new] region in
            guard let self, let new else { return }
            if case .success(let renderer) = renderer { renderer.update(new, region) }
            maskVersion += 1
            canvas?.redraw()
        }
        new?.finished = { [weak self] in self?.maskVersion += 1 }
        attempt { try renderer.get().setMask(new) }
        maskVersion += 1
        canvas?.redraw()
    }

    private var mayDiscardMask: Bool { mask?.isSaved ?? true || confirm("Discard the unsaved mask?", "Its changes will be lost.", "Discard") }

    func newMask() {
        guard let image, mayDiscardMask else { return }
        setMask(Mask(width: image.width, height: image.height))
    }

    func loadMask() {
        guard let url = chooseFile("Load a mask", ["png", "tif", "tiff", "exr"]) else { return }
        editMask(at: url)
    }

    func editMask(at url: URL) {
        guard let image else { return }
        attempt {
            let loaded = try Mask(url: url, turned: image.report?.orientation)
            guard loaded.width == image.width && loaded.height == image.height else {
                throw Failure("The mask is \(loaded.width) × \(loaded.height), but the image is \(image.width) × \(image.height).")
            }
            if mayDiscardMask {
                setMask(loaded)
                panel = .masks
            }
        }
    }

    func saveMask() {
        guard let mask, let url = chooseSave("Save the mask", name: mask.url?.deletingPathExtension().appendingPathExtension("png").lastPathComponent ?? "mask.png", type: "png",
                                             folder: mask.url ?? fuse.output) else { return }
        attempt { try mask.write(to: url) }
        maskVersion += 1
    }

    /// Gives the painted mask to a bracket. It is saved beside the result, but never over a
    /// file that this app did not write from this mask.
    func useMask(for id: Bracket.ID, as role: MaskRole) {
        guard let mask, let index = fuse.brackets.firstIndex(where: { $0.id == id }) else { return }
        if !mask.isSaved || mask.url == nil {
            guard let url = fuse.maskURL(for: fuse.brackets[index], role, of: mask) else { error = "Add photos in Fuse first."; return }
            do { try mask.write(to: url) } catch { self.error = error.localizedDescription; return }
            maskVersion += 1
        }
        fuse.brackets[index].masks[role] = mask.url
        panel = .fuse
    }

    func editMask(_ name: String, _ change: (Mask) -> Void) {
        guard let mask else { return }
        mask.begin()
        change(mask)
        mask.end(name, canvas?.undoManager)
    }

    // MARK: Colour check

    func measureColour() {
        guard let image, colour.corners.count == 4, !colour.measuring else { return }
        guard let script = Tool.colorChecker else { error = "colorchecker.py is missing from the app."; return }
        guard let python = Tool.python else { error = "The colour check needs Homebrew’s Python: brew install python numpy openimageio"; return }
        let result = scratch.appending(path: "colourcheck.json")
        try? FileManager.default.removeItem(at: result)
        var arguments = [script.path, image.url.path, "--json", result.path, "--corners"] + colour.corners.map { "\($0.y),\($0.x)" }
        func add(_ name: String, _ value: String) { if !value.isEmpty { arguments.append("--\(name)=\(value)") } }
        if colour.kind != .file { add("chart", colour.kind.rawValue) } else if let chart = colour.chart {
            add("chart", chart.path)
            if colour.light == .named { add("light", colour.lightName.trimmingCharacters(in: .whitespaces)) }
            if colour.light == .file, let file = colour.lightFile { add("light", file.path); add("light-row", colour.lightRow) }
        }
        add("lux", colour.lux.trimmingCharacters(in: .whitespaces))
        colour.measuring = true
        let tool = helper()
        Task {
            defer { colour.measuring = false; helpers.removeAll { $0 === tool } }
            do {
                let log = Lines(), status = try await tool.run(python, arguments) { log.add($0) }
                guard status == 0 else { throw Failure(log.all.last { !$0.isEmpty } ?? "The colour check failed.") }
                let measured = try Report.decoder.decode(ColourResult.self, from: Data(contentsOf: result))
                if self.image === image { colour.result = measured }
            } catch { self.error = error.localizedDescription }
        }
    }

    // MARK: Closing

    /// A fuse for the user is running or waiting.
    var isFusing: Bool { job?.isActive == true && job?.isPreview == false }
    var hasUnsavedMask: Bool { mask?.isSaved == false }

    /// Ends what the closed window still does and lets go of its memory.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        cancel()
        for tool in helpers { tool.stop(); Turns.shared.leave(tool) }
        (image, mask, explanation) = (nil, nil, nil)
        if case .success(let renderer) = renderer { try? renderer.setImage(nil) }
        try? FileManager.default.removeItem(at: scratch)
    }
}
