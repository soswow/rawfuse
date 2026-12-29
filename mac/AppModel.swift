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
        /// The corner patches to click, in order. By colour, as the chart may lie any way round.
        var corners: [String] {
            switch self {
            case .classic: ["dark brown corner patch", "blue-green corner patch", "black corner patch", "white corner patch"]
            case .spydercheckr24: ["white corner patch, at one end of the greys", "blue-green corner patch, by the logo", "brown corner patch", "black corner patch, at the other end of the greys"]
            case .file: ["top left patch, as your file numbers them", "top right patch", "bottom right patch", "bottom left patch"]
            }
        }
    }
    var corners: [CGPoint] = []  // Image x, y: top left, top right, bottom right, bottom left
    var kind = Chart(rawValue: ChartMemory.saved.kind ?? "") ?? .classic
    var bend = CGPoint.zero      // How far a fisheye lens moved the middle of the chart, in pixels
    var boxSize = ChartGrid.usualBoxSize  // Percent of the distance between patches
    var chart: URL? { didSet { if chart != oldValue { fileSize = chart.flatMap(ChartGrid.size) } } }  // Measured reflectances, for Chart.file
    private var fileSize: ChartGrid.Size?
    var light = Light.image
    var lightName = "", lightRow = "1", lux = ""
    var lightFile: URL?
    /// The same options identify the result on screen and the measurement in progress.
    var measurementArguments: [String]? {
        guard corners.count == 4 else { return nil }
        var arguments = ["--corners"] + corners.map { "\($0.y - 0.5),\($0.x - 0.5)" }  // The tool counts from the middle of the first pixel
        func add(_ name: String, _ value: String) { if !value.isEmpty { arguments.append("--\(name)=\(value)") } }
        if kind != .file { add("chart", kind.rawValue) } else {
            guard let chart else { return nil }
            add("chart", chart.path)
            if light == .named {
                let name = lightName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return nil }
                add("light", name)
            }
            if light == .file {
                guard let lightFile else { return nil }
                add("light", lightFile.path)
                add("light-row", lightRow)
            }
        }
        if bend != .zero { add("bend", "\(bend.y),\(bend.x)") }
        if boxSize != ChartGrid.usualBoxSize { add("box", "\(boxSize)") }
        add("lux", lux.trimmingCharacters(in: .whitespaces))
        return arguments
    }

    private var measured: (options: [String], result: ColourResult)?
    var result: ColourResult? {
        get { measured?.options == measurementArguments ? measured?.result : nil }
        set {
            if let newValue, let options = measurementArguments { measured = (options, newValue) }
            else { measured = nil }
        }
    }
    var measuring = false

    /// Where the patches are, once all corners are marked.
    var grid: ChartGrid? {
        let size: ChartGrid.Size? = switch kind {
        case .classic: .init(rows: 4, cols: 6)
        case .spydercheckr24: .init(rows: 6, cols: 4)
        case .file: fileSize
        }
        return size.flatMap { ChartGrid(corners, $0, bend: bend, boxSize: boxSize) }
    }
    mutating func startOver() { (corners, bend, result) = ([], .zero, nil) }
}

/// A running or finished fuse.
@Observable final class Job {
    enum State: Equatable { case waiting, running, stopping, cancelled, failed, done }
    let output: URL
    var state = State.waiting
    var lines: [String] = []
    @ObservationIgnored let tool = Tool()

    init(output: URL) { self.output = output }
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
    var brushFeather = 0.0  // The share of its radius over which it fades
    var shapeFeather = 0.0  // Image pixels over which the other tools fade
    var brushSize = 80.0  // Image pixels. Apart from the rest, so that dragging its slider does not lay out the tools again
    var colour = ColourSetup()

    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var closeGuard: CloseGuard?  // A window does not keep its delegate
    @ObservationIgnored weak var canvas: CanvasView?
    @ObservationIgnored let renderer = Result { try Renderer() }
    @ObservationIgnored private var replaceAllowed: URL?  // Confirmed in the save dialog
    @ObservationIgnored private var previews = 0
    private var shown: URL?      // The photo in view; nil for a finished image
    private var preparing: URL?  // The photo that will be in view next
    @ObservationIgnored private var preparer: Tool?
    @ObservationIgnored private var developed: [Developed] = []  // The last used last
    @ObservationIgnored private var ahead: (photo: URL, tool: Tool, start: ContinuousClock.Instant)?  // Being developed before anyone asks
    @ObservationIgnored private var unreadable: Set<URL> = []  // Those that failed ahead, not tried again
    @ObservationIgnored private var recalled: ChartState?  // The chart as last saved or read
    var maskBracket: Bracket.ID?  // The bracket and use of the mask to paint
    var maskRole = MaskRole.valid
    @ObservationIgnored private var waiting: (url: URL, panel: Panel?, photo: URL?)?  // To open once the current image is open
    private(set) var finished: URL?  // The last finished image, also while a photo is in view
    private var fused: [String]?  // The recipe it was made from
    @ObservationIgnored private var helpers: [Tool] = []  // Other running programs
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored let scratch: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "rawfuse-app-\(getpid())-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Deletes what windows left behind when the app crashed or was killed. The folder's name
    /// starts with the process it belongs to, and those of running ones stay.
    nonisolated static func clearLeftovers(in place: URL = FileManager.default.temporaryDirectory) {
        for folder in (try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? [] {
            let parts = folder.lastPathComponent.split(separator: "-", maxSplits: 3).map(String.init)  // rawfuse-app-PROCESS-UUID
            guard parts.count == 4, parts[..<2] == ["rawfuse", "app"], let process = pid_t(parts[2]), process > 0, UUID(uuidString: parts[3]) != nil,
                  kill(process, 0) != 0, errno == ESRCH else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Shows the error of a failed action.
    func attempt(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }

    /// Nothing was put into this window yet.
    var isEmpty: Bool { image == nil && opening == nil && fuse.photoCount == 0 && job?.isActive != true }

    /// The photo in view, or about to be.
    var viewed: URL? { preparing ?? shown }
    func isViewed(_ bracket: Bracket) -> Bool { viewed.map(bracket.photos.contains) == true }
    /// What is being opened.
    var busy: String? { preparing?.lastPathComponent ?? opening }

    var title: String {
        if let job, job.isActive {
            return (job.state == .waiting ? "Waiting: " : "Fusing ") + job.output.deletingPathExtension().lastPathComponent
        }
        if let image, shown == nil { return image.url.lastPathComponent }
        return fuse.photoCount == 0 ? "Rawfuse" : fuse.output?.deletingPathExtension().lastPathComponent ?? "Rawfuse"
    }

    var subtitle: String {
        guard let image else { return "" }
        let size = "\(image.width) × \(image.height)"
        guard let shown else { return size }
        let bracket = fuse.brackets.count > 1 ? fuse.brackets.first { $0.photos.contains(shown) }?.name : nil
        return [bracket, shown.lastPathComponent, size].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Files

    /// Dropped files and folders, or files opened from the Finder.
    func receive(_ urls: [URL], bracket: Bracket.ID? = nil) {
        let photos = FuseSetup.rawFiles(in: urls)
        if !photos.isEmpty {
            fuse.add(photos, to: bracket)
            panel = .fuse
            viewFirst()
        } else if let image = urls.first(where: { $0.pathExtension.lowercased() == "exr" }) {
            open(image)
        } else if let setup = urls.first(where: { $0.pathExtension.lowercased() == "json" }) {
            openProject(setup)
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

    /// Opens a project with its result, or else with its first bracket in view.
    func openProject(_ url: URL? = nil) {
        guard let url = url ?? chooseFile("Open a project. It is saved beside the fused image, as “….project.json”.", ["json"]) else { return }
        attempt {
            var new = fuse
            try new.load(url)
            if fuse.photoCount > 0 && !confirm("Replace the photos in Fuse?", "\(url.lastPathComponent) takes their place. The files stay on disk." + (fuse.isEdited ? " What you changed since the last save will be lost." : ""), "Replace") { return }
            (fuse, panel) = (new, .fuse)
            if job?.isActive != true { job = nil }
            if let result = new.result, FileManager.default.fileExists(atPath: result.url.path) {
                (finished, fused) = (result.url, new.isResultCurrent ? new.recipe : nil)
                if !hasUnsavedMask { aimMask(at: new.brackets[0]) }
                open(result.url, then: .fuse)
            } else {
                (finished, fused) = (nil, nil)
                view(new.brackets[0])
            }
        }
    }

    /// The finished image was made from what the Fuse panel shows.
    var isFinishedCurrent: Bool { fused == fuse.recipe }
    var isFinishedViewed: Bool { finished != nil && viewed == nil && image?.url.path == finished?.path }

    /// Goes back from a photo to the finished image. The panel stays.
    func viewFinished() {
        if let finished { open(finished, then: nil) }
    }

    /// Something changed, these photos have no project yet, or it could not be moved yet.
    var canSave: Bool { isEdited || fuse.photoCount > 0 && (fuse.file == nil || !fuse.canMove) }

    /// Saves the mask, if it has changes, and the project.
    @discardableResult func save() -> Bool {
        if hasUnsavedMask && !saveMask() { return false }
        guard fuse.photoCount > 0 else { return true }
        if let problem = fuse.problem { error = "The project cannot be saved yet. \(problem)"; return false }
        guard let url = fuse.projectURL else { return false }
        if url != fuse.file && FileManager.default.fileExists(atPath: url.path) &&
            !confirm("Replace \(url.lastPathComponent)?", "It is already in “\(url.deletingLastPathComponent().lastPathComponent)”.", "Replace") { return false }
        do { try fuse.save(to: url) } catch { self.error = error.localizedDescription; return false }
        return true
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
        if photos.isEmpty { error = "There are no raw photos in that folder." } else { fuse.add(photos, to: bracket); viewFirst() }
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
        fuse.file = nil  // The project goes beside the result, under its name
        replaceAllowed = FileManager.default.fileExists(atPath: url.path) ? url : nil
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

    /// Shows an EXR, which may be made of a single `photo` to look at.
    func open(_ url: URL, then next: Panel? = .inspect, photo: URL? = nil) {
        guard !isClosed else { return }
        if photo == nil { stopPreparing() }
        guard opening == nil else { waiting = (url, next, photo); return }
        opening = (photo ?? url).lastPathComponent
        Task {
            defer {
                opening = nil
                if photo != nil && preparing == photo { preparing = nil }
                if let (url, next, photo) = waiting { waiting = nil; open(url, then: next, photo: photo) } else { lookAhead() }
            }
            do {
                let renderer = try renderer.get()
                let (loaded, prepared) = try await Task.detached(priority: .userInitiated) {
                    let image = try LoadedImage(url: url)
                    return (image, try renderer.prepare(image))
                }.value
                guard !isClosed else { return }
                let sameSize = loaded.width == image?.width && loaded.height == image?.height
                if let mask, !sameSize {
                    if !mask.isSaved && !confirm("Discard the unsaved mask?", "\(url.lastPathComponent) has another size, so the mask does not fit it.", "Discard") { return }
                    setMask(nil)
                }
                renderer.show(prepared)
                try renderer.setMask(mask)
                let brightness = photo.flatMap { bracketBrightness(for: $0, loaded) }
                (image, shown) = (loaded, photo)
                (pixel, explanation) = (nil, nil)
                recallChart(in: loaded)
                view.exposure = brightness ?? loaded.suggestedExposure
                if !sameSize { canvas?.fit() }
                canvas?.redraw()
                if let next { panel = next }
                if panel == .masks { showBracketMask() }
                if url.path.hasPrefix(scratch.path) == false { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
                trimDeveloped()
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
        if hasUnsavedMask, let url = mask?.url, fuse.uses(of: url) > 0 {
            window?.makeKeyAndOrderFront(nil)
            let alert = NSAlert()
            alert.messageText = "Save the changes to \(url.lastPathComponent) first?"
            alert.informativeText = "This fuse uses the mask as it is in the file."
            for title in ["Save and Fuse", "Cancel", "Fuse Without Them"] { alert.addButton(withTitle: title) }
            switch alert.runModal() {
            case .alertFirstButtonReturn: guard saveMask(), fuse.uses(of: mask?.url) > 0 else { return }
            case .alertSecondButtonReturn: return
            default: break
            }
        }
        guard !FuseSetup.reserved.contains(output.path) else {
            error = "Another window is making \(output.lastPathComponent). Choose another name, or wait until it is done."
            return
        }
        let replacements = fuse.replacements(approved: replaceAllowed)
        if !replacements.confirm.isEmpty {
            let names = replacements.confirm.map(\.lastPathComponent).formatted(.list(type: .and))
            guard confirm("Replace \(names)?", "It is already in “\(output.deletingLastPathComponent().lastPathComponent)”.", "Replace") else { return }
        }
        replaceAllowed = nil
        attempt {
            let project = fuse.manifestURL(for: output), report = scratch.appending(path: project.lastPathComponent)
            let arguments = try fuse.queuedArguments(output: output, force: replacements.force, in: scratch)
            try fuse.save(to: project)
            try? FileManager.default.removeItem(at: report)
            FuseSetup.reserved.insert(output.path)
            // The report goes into the project. The image names the file it is in.
            start(["--report", report.path] + arguments, Job(output: output), report: report, recipe: fuse.recipe, digest: fuse.digest(for: output))
        }
    }

    /// One display exposure for a whole bracket, that of its middle photo, so that dark photos
    /// look dark and bright ones bright. The user's own setting stays within the bracket.
    private func bracketBrightness(for photo: URL, _ loaded: LoadedImage) -> Float? {
        guard let bracket = fuse.brackets.first(where: { $0.photos.contains(photo) }) else { return nil }
        if let shown, image != nil, bracket.photos.contains(shown) { return view.exposure }
        guard let middle = bracket.middlePhoto, middle != photo, let own = PhotoRow.settings(of: photo), let reference = PhotoRow.settings(of: middle) else { return nil }
        return loaded.suggestedExposure + own.exposure.stops(above: reference.exposure)
    }

    /// Shows a raw photo, through a quick fuse of that one frame. The panel stays.
    func preview(_ photo: URL) {
        // An unsaved mask stays meant for the bracket it was painted for.
        if let bracket = fuse.brackets.first(where: { $0.photos.contains(photo) }), bracket.id != maskBracket, !hasUnsavedMask { aimMask(at: bracket) }
        guard viewed != photo else { return }
        stopPreparing()
        preparing = photo
        if let ready = ready(photo) { open(ready, then: nil, photo: photo); return }
        // One that is being developed opens when it is done, but starting again with all speed is
        // quicker when it has only begun.
        if let ahead, ahead.photo == photo, ahead.start.duration(to: .now) > .seconds(1) { return }
        stopLookingAhead()
        let tool = helper()
        preparer = tool
        Task {
            defer { helpers.removeAll { $0 === tool } }
            do {
                // One photo is quick, so looking at it does not wait for a fuse.
                let output = try await develop(photo, tool, packed: false, .userInitiated)
                guard preparer === tool, !isClosed else { return }  // Another one was chosen since
                open(output, then: nil, photo: photo)
            } catch {
                guard preparer === tool else { return }
                stopPreparing()
                self.error = error.localizedDescription
            }
        }
    }

    /// A photo made into an image to look at, kept so that going back to it is quick.
    private struct Developed { let photo: URL, file: URL, modified: Date?, isPacked: Bool, size: Int }

    private static func modified(_ url: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }

    /// The image of a photo, if there is one and the photo has not changed since.
    func ready(_ photo: URL) -> URL? {
        guard let index = developed.lastIndex(where: { $0.photo == photo && $0.modified == Self.modified(photo) }) else { return nil }
        developed.append(developed.remove(at: index))
        return developed[developed.count - 1].file
    }

    private func develop(_ photo: URL, _ tool: Tool, packed: Bool, _ quality: QualityOfService) async throws -> URL {
        previews += 1
        let output = scratch.appending(path: "\(photo.deletingPathExtension().lastPathComponent) \(previews).exr"), modified = Self.modified(photo)
        let log = Lines(), status = try await tool.run(Tool.rawfuse, ["-o", output.path, "--aux", "--compression", packed ? "zip" : "none", photo.path], in: scratch, quality: quality) { log.add($0) }
        guard status == 0 else { throw Failure(log.all.last ?? "\(photo.lastPathComponent) cannot be read.") }
        let size = (try? FileManager.default.attributesOfItem(atPath: output.path))?[.size] as? Int
        developed.append(Developed(photo: photo, file: output, modified: modified, isPacked: packed, size: size ?? 0))
        trimDeveloped()
        return output
    }

    /// How much disk space the developed photos may take: a quarter of what is free, up to 3 GB.
    private var room: Int {
        let free = try? scratch.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return min(3_000_000_000, Int(free ?? 0) / 4)
    }

    /// Deletes the images used longest ago when they take too much space, but not the one in view.
    private func trimDeveloped() {
        var excess = developed.map(\.size).reduce(0, +) - room
        developed.removeAll { old in
            guard excess > 0, old.file != image?.url, old.photo != preparing else { return false }
            for file in [old.file, old.file.deletingPathExtension().appendingPathExtension("json")] { try? FileManager.default.removeItem(at: file) }
            excess -= old.size
            return true
        }
    }

    /// Develops the other photos of the bracket in view, the nearest first, while nothing
    /// else needs the processor. A click on one of them then shows it at once.
    private func lookAhead() {
        guard ahead == nil, !isClosed, preparing == nil, let shown, !isFusing, !Turns.shared.busy, !ProcessInfo.processInfo.isLowPowerModeEnabled,
              let photos = fuse.brackets.first(where: { $0.photos.contains(shown) })?.photos, let at = photos.firstIndex(of: shown),
              let largest = developed.map(\.size).max(), largest > 0 else { return }
        let packed = developed.filter(\.isPacked).map(\.size).max() ?? largest  // What each takes, beside the one in view
        let nearest = photos.indices.sorted { (abs($0 - at), -$0) < (abs($1 - at), -$1) }.dropFirst().prefix(max(0, (room - largest) / packed)).map { photos[$0] }
        guard let photo = nearest.reversed().filter({ ready($0) == nil && !unreadable.contains($0) }).last else { return }  // Asking marks the nearest as used last
        let tool = helper()
        ahead = (photo, tool, .now)
        Task {
            let result: Result<URL, Error>
            do { result = .success(try await develop(photo, tool, packed: true, .utility)) } catch { result = .failure(error) }
            helpers.removeAll { $0 === tool }
            guard ahead?.tool === tool, !isClosed else { return }  // Stopped
            ahead = nil
            if case .failure = result { unreadable.insert(photo) }
            guard preparing == photo else { return lookAhead() }
            switch result {
            case .success(let file): open(file, then: nil, photo: photo)
            case .failure(let error):
                stopPreparing()
                self.error = error.localizedDescription
            }
        }
    }

    private func stopLookingAhead() {
        ahead?.tool.stop()
        self.ahead = nil
    }

    /// Shows a bracket by its middle photo.
    func view(_ bracket: Bracket) {
        if let photo = bracket.middlePhoto { preview(photo) }
    }

    /// Shows the photos added to an empty window that is in front. Those in other tabs wait
    /// until they are, because each open image takes much memory.
    func viewFirst() {
        guard image == nil, busy == nil, previews == 0, let window, window.isKeyWindow || NSApp.keyWindow == nil && window.isMainWindow,
              let bracket = fuse.brackets.first(where: { !$0.photos.isEmpty }) else { return }
        view(bracket)
    }

    private func stopPreparing() {
        preparer?.stop()
        (preparing, preparer) = (nil, nil)
    }

    private func start(_ arguments: [String], _ job: Job, report: URL, recipe: [String], digest: String) {
        self.job = job
        if ahead?.photo != preparing { stopLookingAhead() }  // Else someone waits for it
        func run() async throws -> Int32 {
            if job.state == .waiting { job.state = .running }
            return try await job.tool.run(Tool.rawfuse, arguments, in: job.output.deletingLastPathComponent()) { line in
                let text = line.hasPrefix("rawfuse: ") ? String(line.dropFirst(9)) : line
                Task { @MainActor in job.lines.append(text) }
            }
        }
        Task {
            do {
                let status = try await Turns.shared.run(job.tool, run)
                job.state = status == 0 ? .done : job.state == .stopping ? .cancelled : .failed
            } catch {
                job.lines.append(error.localizedDescription)
                job.state = .failed
            }
            FuseSetup.reserved.remove(job.output.path)
            if job.state == .done {
                (finished, fused) = (job.output, recipe)
                attempt { try fuse.finish(FusedResult(url: job.output, digest: digest, report: FusedResult.report(at: report, brackets: FuseSetup.queuedBrackets(in: scratch)))) }
            }
            fuse.nameResult()  // Where the next result goes
            guard !isClosed else { return }
            if job.state == .done { open(job.output) }
            if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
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

    /// The bracket and the use that the mask panel works on.
    var maskTarget: (bracket: Bracket, role: MaskRole) {
        let bracket = fuse.brackets.first { $0.id == maskBracket } ?? fuse.brackets[0]
        return (bracket, fuse.roles(for: bracket).contains(maskRole) ? maskRole : .valid)
    }

    /// Turns to a bracket, and to a mask it has.
    func aimMask(at bracket: Bracket) {
        maskBracket = bracket.id
        maskRole = fuse.roles(for: bracket).first { bracket.masks[$0] != nil } ?? .valid
    }

    /// Opens the mask that the bracket has for the chosen use. Unsaved painting stays.
    func showBracketMask(quietly: Bool = true) {
        let (bracket, role) = maskTarget
        guard let image else { if busy == nil { view(bracket) }; return }
        guard !hasUnsavedMask else { return }
        if let url = bracket.masks[role] {
            guard mask?.url != url else { return }
            do {
                let loaded = try Mask(url: url, turned: image.report?.orientation)
                guard loaded.width == image.width && loaded.height == image.height else {
                    throw Failure("The mask is \(loaded.width) × \(loaded.height), but the image is \(image.width) × \(image.height).")
                }
                setMask(loaded)
            } catch {
                setMask(nil)
                if !quietly { self.error = error.localizedDescription }
            }
        } else if let url = mask?.url, fuse.brackets.contains(where: { $0.masks.values.contains(url) }) {
            setMask(nil)  // It belongs to another bracket or use
        }
    }

    func editMask(of bracket: Bracket, as role: MaskRole) {
        guard mayDiscardMask else { return }
        if hasUnsavedMask { setMask(nil) }
        (maskBracket, maskRole) = (bracket.id, role)
        showBracketMask(quietly: false)
        panel = .masks
    }

    /// Saves the mask to its own file, or asks for a name if it has none yet.
    @discardableResult func saveMask() -> Bool {
        guard let mask, let url = mask.saveURL else { saveMaskAs(); return mask?.isSaved == true }
        do { try mask.write(to: url) } catch { self.error = error.localizedDescription; return false }
        if fuse.uses(of: url) > 0 { fused = nil }  // The next result differs
        maskVersion += 1
        return true
    }

    func saveMaskAs() {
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

    /// Marks the chart where it was marked before in the same photos: in the project, in an
    /// earlier session, or in the project beside the image.
    private func recallChart(in image: LoadedImage) {
        let photos = fuse.sameView(as: image.sources)
        let marks = [fuse.chart, ChartMemory.saved.mark(in: photos, image.width, image.height)] + FuseSetup.projects(beside: image.url).map(ChartMemory.mark)
        let mark = marks.compactMap { $0 }.first { $0.isIn(photos) && $0.width == image.width && $0.height == image.height }
        if let mark, let kind = ColourSetup.Chart(rawValue: mark.kind) {
            colour.kind = kind
            if let patches = mark.patches { colour.chart = URL(filePath: patches) }
        }
        (colour.corners, colour.bend, colour.boxSize, colour.result) = (mark?.corners ?? [], mark?.bend ?? .zero, mark?.box ?? ChartGrid.usualBoxSize, nil)
        recalled = chartState
        if let mark, fuse.chart == nil {
            let isEdited = fuse.isEdited
            keepChart(mark, photos)
            if fuse.isKnown && !isEdited { fuse.settle() }  // The user changed nothing
        }
    }

    private struct ChartState: Equatable { let kind: ColourSetup.Chart, patches: URL?, corners: [CGPoint], bend: CGPoint, boxSize: Double }
    private var chartState: ChartState { ChartState(kind: colour.kind, patches: colour.chart, corners: colour.corners, bend: colour.bend, boxSize: colour.boxSize) }

    /// Called when the chart, its corners, its bend or the size of its boxes change, by the user or by opening another image.
    func rememberChart() {
        guard let image, chartState != recalled, canvas?.isMovingChart != true else { return }  // The canvas calls again when it is done
        let wasComplete = recalled?.corners.count == 4
        recalled = chartState
        var memory = ChartMemory.saved
        memory.kind = colour.kind.rawValue
        let photos = fuse.sameView(as: image.sources)
        if colour.corners.count == 4 {
            let mark = ChartMemory.Mark(photos: photos, width: image.width, height: image.height, kind: colour.kind.rawValue,
                                        patches: colour.kind == .file ? colour.chart?.path : nil, corners: colour.corners, bend: colour.bend == .zero ? nil : colour.bend,
                                        box: colour.boxSize == ChartGrid.usualBoxSize ? nil : colour.boxSize)
            memory.remember(mark)
            keepChart(mark, photos)
        } else if wasComplete || colour.corners.isEmpty {
            // Undo Last also discards the old four-corner chart.
            memory.forget(photos, image.width, image.height)
            keepChart(nil, photos)
        }
        if memory != ChartMemory.saved { ChartMemory.saved = memory }
    }

    /// Puts the chart in the project, if it is about these photos.
    private func keepChart(_ mark: ChartMemory.Mark?, _ photos: [String]) {
        guard fuse.align == .off else { return }  // Hand-held photos each show it elsewhere
        if !Set(fuse.brackets.flatMap(\.photos).map { $0.standardizedFileURL.path }).isDisjoint(with: photos) { fuse.chart = mark }
    }

    func measureColour() {
        guard let image, let options = colour.measurementArguments, !colour.measuring else { return }
        guard let script = Tool.colorChecker else { error = "colorchecker.py is missing from the app."; return }
        guard let python = Tool.python else { error = "The colour check needs Homebrew’s Python: brew install python numpy openimageio"; return }
        let result = scratch.appending(path: "colourcheck.json")
        try? FileManager.default.removeItem(at: result)
        let arguments = [script.path, image.url.path, "--json", result.path] + options
        colour.result = nil
        colour.measuring = true
        let tool = helper()
        Task {
            defer { colour.measuring = false; helpers.removeAll { $0 === tool } }
            do {
                let log = Lines(), status = try await tool.run(python, arguments) { log.add($0) }
                guard status == 0 else { throw Failure(log.all.last { !$0.isEmpty } ?? "The colour check failed.") }
                let measured = try Report.decoder.decode(ColourResult.self, from: Data(contentsOf: result))
                if self.image === image && colour.measurementArguments == options { colour.result = measured }
            } catch { self.error = error.localizedDescription }
        }
    }

    // MARK: Closing

    /// A fuse for the user is running or waiting.
    var isFusing: Bool { job?.isActive == true }
    var hasUnsavedMask: Bool { mask?.isSaved == false }
    var hasUnsavedProject: Bool { fuse.isEdited }
    var isEdited: Bool { hasUnsavedMask || hasUnsavedProject }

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
