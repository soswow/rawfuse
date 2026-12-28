import ImageIO
import SwiftUI

struct FusePanel: View {
    @Bindable var model: AppModel
    @State private var showSettings = false
    @State private var showCommand = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ForEach($model.fuse.brackets) { $bracket in BracketBox(model: model, bracket: $bracket) }
                    Picker("Camera", selection: $model.fuse.align) {
                        Text("On a tripod").tag(Align.off)
                        Text("Hand-held, align the photos").tag(Align.apply)
                        Text("Only measure the movement").tag(Align.report)
                    }
                    if model.fuse.photoCount > 0 {
                        Button("Add Another Bracket", systemImage: "plus") { model.fuse.addBracket() }
                            .help("Photos of the same view through a dark filter, or with the sun blocked")
                    }
                } header: { Text("1. Photos") } footer: {
                    if model.fuse.brackets.count > 1 { Text("The first bracket is the main one. The others fill what it could not record.") }
                }
                Section {
                    LabeledContent {
                        Button("Change…") { model.chooseOutput() }
                    } label: {
                        Text(model.fuse.output?.lastPathComponent ?? "Set when you add photos")
                        if let output = model.fuse.output { Text(output.deletingLastPathComponent().path(percentEncoded: false)).lineLimit(2).truncationMode(.middle) }
                    }
                    if model.fuse.photoCount > 0, let project = model.fuse.projectURL {
                        LabeledContent {
                            Button("Save") { model.save() }.disabled(!model.canSave).help("Save the project without fusing (⌘S)")
                        } label: {
                            Text(project.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Text(model.fuse.file == nil ? "Project, not saved yet" : model.hasUnsavedProject ? "Project, edited" : "Project, saved")
                        }
                    }
                } header: { Text("2. Save as") } footer: {
                    if model.fuse.photoCount > 0 { Text("The project keeps the photos, masks, chart, settings and the finished image together. Fuse saves it too.") }
                }
                Section(isExpanded: $showSettings) { Settings(model: model) } header: { Text("Settings (the defaults suit most brackets)") }
                Section(isExpanded: $showCommand) {
                    Text(model.fuse.commandLine.isEmpty ? "Add photos first." : model.fuse.commandLine).font(.caption.monospaced()).textSelection(.enabled)
                } header: { Text("The same on the command line") }
            }
            .formStyle(.grouped)
            // Shows what the colour check or a project set.
            .onChange(of: model.fuse.white, initial: true) { if model.fuse.white != .median { showSettings = true } }
            Divider()
            FuseBar(model: model).padding(14)
        }
    }
}

/// The Fuse button with the progress and result, always in view.
private struct FuseBar: View {
    let model: AppModel
    @State private var showLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let job = model.job {
                HStack {
                    switch job.state {
                    case .waiting: ProgressView().controlSize(.small); Text("Waiting for another fuse to finish…")
                    case .running: ProgressView().controlSize(.small); Text("Fusing…")
                    case .stopping: ProgressView().controlSize(.small); Text("Stopping…")
                    case .cancelled: Label("Stopped", systemImage: "stop.circle")
                    case .failed: Label("The fuse failed", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    case .done: Label("Saved \(job.output.lastPathComponent)", systemImage: "checkmark.circle").foregroundStyle(.green).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button(showLog ? "Hide Log" : "Log") { showLog.toggle() }.buttonStyle(.link)
                    if job.state == .done { finishedButtons(job.output) }
                }
                if job.state == .failed { Text(job.lines.last ?? "").font(.callout).textSelection(.enabled) }
                else if job.isActive, let last = job.lines.last { Text(last).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail) }
                if showLog {
                    ScrollView {
                        Text(job.lines.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.defaultScrollAnchor(.bottom).frame(height: 180)
                }
            }
            if model.job?.isActive != true, model.job?.state != .done, let finished = model.finished {
                HStack {
                    if model.isFinishedCurrent { Label("\(finished.lastPathComponent) is up to date", systemImage: "checkmark.circle").foregroundStyle(.green).lineLimit(1).truncationMode(.middle) }
                    else { Label("Changed since \(finished.lastPathComponent)", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    Spacer()
                    finishedButtons(finished)
                }
            }
            HStack {
                Button { model.startFuse() } label: {
                    let count = model.fuse.photoCount
                    Text(count == 0 ? "Fuse & Save" : "Fuse \(count) Photo\(count == 1 ? "" : "s") & Save").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!model.canFuse).help("Make the image, and save it with the project")
                if model.job?.isActive == true { Button("Stop") { model.cancel() }.controlSize(.large).disabled(model.job?.canStop != true) }
            }
            if model.job?.isActive != true, let problem = model.fuse.problem { Text(problem).font(.callout).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func finishedButtons(_ url: URL) -> some View {
        Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.labelStyle(.iconOnly).help("Show the finished image in Finder.")
        let isViewed = model.isFinishedViewed
        Button(isViewed ? "Viewing" : "View", systemImage: isViewed ? "eye.fill" : "eye") { model.viewFinished() }
            .disabled(isViewed || model.busy == url.lastPathComponent).help("Show the finished image again.")
    }
}

private struct BracketBox: View {
    let model: AppModel
    @Binding var bracket: Bracket
    @State private var targeted = false

    private var isMain: Bool { model.fuse.brackets.first?.id == bracket.id }
    private var several: Bool { model.fuse.brackets.count > 1 }
    @State private var parts: [[URL]] = []
    @State private var showMasks = false
    @State private var showPhotos = false

    private var photoList: some View {
        ForEach(bracket.photos, id: \.self) { photo in
            PhotoRow(photo: photo, isViewed: model.viewed == photo, look: { model.preview(photo) }) { bracket.photos.removeAll { $0 == photo } }
                .contextMenu {
                    Button("View This Photo") { model.preview(photo) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([photo]) }
                }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if several {
                HStack {
                    TextField("Name", text: $bracket.name).labelsHidden().textFieldStyle(.roundedBorder)
                    if !isMain { Button("Move Up", systemImage: "arrow.up") { model.fuse.moveUp(bracket.id) }.labelStyle(.iconOnly).help("Move this bracket up. The first one is the main bracket.") }
                    Button("Remove", systemImage: "trash") { let id = bracket.id; model.fuse.brackets.removeAll { $0.id == id } }.labelStyle(.iconOnly).help("Remove this bracket. The photos stay on disk.")
                }
            }
            if parts.count > 1 && Set(parts.joined()) == Set(bracket.photos) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("The exposures start over, so these look like \(parts.count) brackets. Fused as one, whatever changed between them is lost.", systemImage: "square.stack.3d.up").font(.callout).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Split into \(parts.count) Brackets") { model.fuse.split(bracket.id, into: parts) }
                            .help("For brackets of the same view, through a dark filter or with the sun blocked. They are fused into one image.")
                        if !several {
                            Button("Open as \(parts.count) Tabs") {
                                bracket.photos = parts[0]
                                Stacks.shared.open(Array(parts.dropFirst()), besides: model)
                            }.help("For different views. Each bracket gets its own tab and its own image.")
                        }
                    }
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(.orange.opacity(0.15), in: .rect(cornerRadius: 8))
            }
            if bracket.photos.isEmpty {
                Label("Drop photos or a folder here", systemImage: "square.and.arrow.down").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])) }
            } else {
                if several {  // The whole list of every bracket would be long
                    HStack(spacing: 2) { ForEach(bracket.photos.prefix(8), id: \.self) { photo in Thumbnail(photo: photo, isViewed: model.viewed == photo) { model.preview(photo) }.frame(maxWidth: 48, maxHeight: 32) } }
                    DisclosureGroup("\(bracket.photos.count) photo\(bracket.photos.count == 1 ? "" : "s"), from \(bracket.photos[0].lastPathComponent)", isExpanded: $showPhotos) { photoList }.lineLimit(1).truncationMode(.middle)
                } else { photoList }
            }
            HStack {
                if !bracket.photos.isEmpty {
                    let isViewed = model.isViewed(bracket)
                    Button(isViewed ? "Viewing" : "View", systemImage: isViewed ? "eye.fill" : "eye") { model.view(bracket) }
                        .disabled(isViewed).help("Show the middle photo of this bracket. Click a thumbnail for a darker or brighter one.")
                }
                Button(bracket.photos.isEmpty ? "Choose Photos…" : "Add More…") { model.choosePhotos(for: bracket.id) }
                if !bracket.photos.isEmpty { Button("Clear") { bracket.photos = [] } }
            }
            if isMain && bracket.isFiltered {
                Toggle("Dark filter (ND)", isOn: $bracket.isFiltered)
            } else if !isMain {
                Toggle("Dark filter (ND)", isOn: $bracket.isFiltered).help("Turn on if these photos were taken through a dark filter that the main bracket did not have. They are brightened to match.")
                if bracket.isFiltered {
                    Toggle("Measure its strength", isOn: $bracket.measuresFilter).help("Compares these photos with another bracket. Turn off to type the strength yourself.")
                    if !bracket.measuresFilter { TextField("Strength in stops", text: $bracket.stops, prompt: Text("9.8, or R,G,B")) }
                }
                let references = model.fuse.references(for: bracket)
                if bracket.filter != .none && references.count > 1 {
                    Picker("Compare with", selection: Binding { model.fuse.reference(of: bracket)?.id } set: { bracket.reference = $0 }) {
                        ForEach(references) { Text($0.name).tag(Optional($0.id)) }
                    }.help("The filter’s strength is measured against this bracket. With the sun in view, choose the one that also sees the sun: both then have the same glare.")
                }
                if bracket.filter != .none && bracket.masks[.valid] == nil {
                    Text("If the filter covers only part of the view, mark that part as “\(MaskRole.valid.label)” under Masks.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Even out glare", isOn: $bracket.matchGlare).help("Subtracts the smooth haze that this bracket has and the ones above it do not.")
            }
            let masks = model.fuse.roles(for: bracket).count { bracket.masks[$0] != nil }
            if several || masks > 0 {
                DisclosureGroup(masks == 0 ? "Masks" : "Masks (\(masks))", isExpanded: $showMasks) {
                    ForEach(model.fuse.roles(for: bracket)) { role in
                        LabeledContent(role.label) {
                            Text(bracket.masks[role]?.lastPathComponent ?? "None").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            if bracket.masks[role] != nil {
                                Button("Edit") { model.editMask(of: bracket, as: role) }.help("Open this mask over the image")
                                Button("Clear") { bracket.masks[role] = nil }
                            }
                            else { Button("Choose…") { if let url = model.chooseFile(role.label, ["png", "tif", "tiff", "exr"]) { bracket.masks[role] = url } } }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .task(id: bracket.photos) {
            let photos = bracket.photos
            parts = await Task.detached { FuseSetup.brackets(in: photos, photos.map { PhotoRow.settings(of: $0)?.exposure }) }.value
        }
        .background {
            let shape = RoundedRectangle(cornerRadius: 8)
            if targeted { shape.fill(.tint.opacity(0.15)).padding(-6) }
            else if several && model.isViewed(bracket) { shape.fill(.tint.opacity(0.08)).strokeBorder(.tint.opacity(0.7), lineWidth: 1.5).padding(-6) }
        }
        .dropDestination(for: URL.self) { urls, _ in model.receive(urls, bracket: bracket.id); return true } isTargeted: { targeted = $0 }
    }
}

private struct Thumbnail: View {
    let photo: URL
    let isViewed: Bool
    let look: () -> Void
    @State private var image: CGImage?
    @State private var isHovered = false
    private static let made = NSCache<NSURL, CGImage>()

    var body: some View {
        Button(action: look) {
            if let image { Image(decorative: image, scale: 2).resizable().scaledToFit() } else { Rectangle().fill(.quaternary) }
        }
        .buttonStyle(.plain).clipShape(.rect(cornerRadius: 3))
        .brightness(isHovered ? 0.12 : 0)
        .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(.tint, lineWidth: isViewed ? 2.5 : isHovered ? 1.5 : 0) }
        .onHover { isHovered = $0 }.pointerStyle(.link)
        .help("View \(photo.lastPathComponent). The dark photos show the brightest areas, the bright ones the shadows. The fuse uses them all.").accessibilityLabel("View \(photo.lastPathComponent)")
        .accessibilityAddTraits(isViewed ? .isSelected : [])
        .task(id: photo) {
            let photo = photo
            image = Self.made.object(forKey: photo as NSURL)
            if image != nil { return }
            image = await Task.detached(priority: .utility) { Self.read(photo) }.value
            if let image { Self.made.setObject(image, forKey: photo as NSURL) }
        }
    }

    /// Quick Look draws some DNGs black, so the photo is read here.
    private nonisolated static func read(_ url: URL) -> CGImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 96] as [CFString: Any]
        return CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
    }
}

struct PhotoRow: View {
    let photo: URL
    let isViewed: Bool
    let look, remove: () -> Void

    init(photo: URL, isViewed: Bool, look: @escaping () -> Void, remove: @escaping () -> Void) { (self.photo, self.isViewed, self.look, self.remove) = (photo, isViewed, look, remove) }
    @State private var exposure = ""
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Thumbnail(photo: photo, isViewed: isViewed, look: look).frame(width: 48, height: 32)
            Button(action: look) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(photo.lastPathComponent).lineLimit(1).truncationMode(.middle).fontWeight(isViewed ? .semibold : .regular)
                    Text(exposure).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain).pointerStyle(.link)
            Button("Remove", systemImage: "xmark", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
        }
        .background { if isHovered || isViewed { RoundedRectangle(cornerRadius: 5).fill(.tint.opacity(isViewed ? 0.18 : 0.08)).padding(-3) } }
        .onHover { isHovered = $0 }
        .help(photo.path(percentEncoded: false))
        .task(id: photo) {
            let photo = photo
            exposure = await Task.detached { Self.settings(of: photo)?.text ?? "" }.value
        }
    }

    nonisolated static func settings(of url: URL) -> (exposure: Exposure, text: String)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let exif = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let time = exif[kCGImagePropertyExifExposureTime] as? Double, time > 0 else { return nil }
        let aperture = (exif[kCGImagePropertyExifFNumber] as? Double).flatMap { $0 > 0 ? $0 : nil }
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Double])?.first
        let text = [time < 0.3 ? "1/\(Int((1 / time).rounded())) s" : "\(number(time, 3)) s", aperture.map { "f/\(number($0, 3))" }, iso.map { "ISO \(number($0, 6))" }]
        return (Exposure(time: time, aperture: aperture, iso: iso), text.compactMap { $0 }.joined(separator: "   "))
    }
}

private struct Settings: View {
    @Bindable var model: AppModel
    var body: some View {
        Picker("Colours", selection: $model.fuse.space) { Text("ACES AP0").tag("aces"); Text("Camera RGB").tag("camera") }
        Picker("White", selection: $model.fuse.chosenWhite) {
            Text("As shot (median)").tag(White.median)
            Text("As shot (reference frame)").tag(White.reference)
            Text("As shot (one frame)").tag(White.frame)
            Text("Under a named light").tag(White.illuminant)
            Text("My multipliers").tag(White.custom)
        }
        switch model.fuse.white {
        case .illuminant: TextField("Light", text: $model.fuse.whiteText, prompt: Text("D55 or 3200K"))
        case .custom: TextField("R,G,B", text: $model.fuse.whiteText, prompt: Text("2.0,1,1.6"))
        case .frame: TextField("Frame number", text: $model.fuse.whiteText, prompt: Text("1"))
        default: EmptyView()
        }
        Picker("Matrix", selection: $model.fuse.matrix) {
            Text("Best available").tag(MatrixChoice.auto)
            Text("From measured sensitivities").tag(MatrixChoice.spectral)
            Text("From the file").tag(MatrixChoice.metadata)
            Text("LibRaw’s").tag(MatrixChoice.adobe)
        }
        Picker("Brightness", selection: $model.fuse.brightness) {
            Text("Like a middle photo").tag(Brightness.geomean)
            Text("cd/m²").tag(Brightness.luminance)
            Text("Rate per second").tag(Brightness.none)
            Text("My number").tag(Brightness.custom)
        }
        if model.fuse.brightness == .custom {
            TextField("Number", text: $model.fuse.brightnessText, prompt: Text("0.0138")).help("Measure it in Colour check and use it for every image in the same light")
        }
        if model.fuse.brightness == .luminance {
            TextField("Constant", text: $model.fuse.luminanceConstant, prompt: Text("nominal 1.2")).help("Measure it in Colour check for true cd/m²")
            TextField("f-number", text: $model.fuse.fNumber, prompt: Text("from the file"))
        }
        Picker("Demosaic", selection: $model.fuse.demosaic) {
            Text("Bilinear").tag(Demosaic.bilinear)
            Text("Sharper (mhc)").tag(Demosaic.mhc)
            Text("Merge each colour (splat)").tag(Demosaic.splat)
        }
        Toggle("Remove the lens’s colour fringes", isOn: $model.fuse.removeFringes)
            .help("Chromatic aberration: magenta and green edges that grow towards the border, and purple around bright ones. It is measured in the image, for each lens of a dual fisheye, and left alone where no lens curve fits it.")
        Toggle("Save flags and sources too", isOn: $model.fuse.aux)
            .help("Where the image is clipped, moving or filled, which bracket each pixel came from and how many photos measured it. Inspect shows them. They take little space.")
        Toggle("Save noise too", isOn: $model.fuse.noise)
            .help("How uncertain each pixel’s colour is, for Inspect and for denoising. It can make the file several times larger and does not change the image.")
        TextField("Other options", text: $model.fuse.other, prompt: Text("--noise 3e-5,2e-8"))
    }
}
