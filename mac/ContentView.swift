import SwiftUI

/// Numbers as the command line prints them: `digits` significant ones.
func number(_ value: Double?, _ digits: Int = 6) -> String {
    guard let value, value.isFinite else { return "–" }
    return String(format: "%.\(digits)g", value)
}

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Canvas(model: model)
                if model.image == nil && model.busy == nil { Welcome(model: model) }
                if let name = model.busy {
                    ProgressView("Opening \(name)…").padding(20).background(.regularMaterial, in: .rect(cornerRadius: 10))
                }
                if dropping {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 3).padding(8).allowsHitTesting(false)
                }
            }
            Divider()
            ViewBar(model: model)
        }
        .dropDestination(for: URL.self) { urls, _ in model.receive(urls); return true } isTargeted: { dropping = $0 }
        .inspector(isPresented: .constant(true)) {
            Group {
                switch model.panel {
                case .fuse: FusePanel(model: model)
                case .inspect: InspectPanel(model: model)
                case .masks: MaskPanel(model: model)
                case .colour: ColourPanel(model: model)
                }
            }
            .inspectorColumnWidth(min: 340, ideal: 400, max: 620)
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Task", selection: $model.panel) {
                    ForEach(Panel.allCases) { Label($0.rawValue, systemImage: $0.symbol).labelStyle(.titleAndIcon).tag($0) }
                }.pickerStyle(.segmented)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Open Image…", systemImage: "folder") { model.chooseImage() }.help("Open a fused EXR, or look at one raw photo")
            }
        }
        .navigationTitle(model.title)
        .navigationSubtitle(model.subtitle)
        .alert("Something went wrong", isPresented: Binding { model.error != nil } set: { if !$0 { model.error = nil } }) {} message: { Text(model.error ?? "") }
        .onChange(of: model.panel) {
            if model.panel == .masks { model.showBracketMask() }
            model.canvas?.redraw()
        }
        .onChange(of: model.colour.corners) { model.rememberChart() }
        .onChange(of: model.colour.boxSize) { model.rememberChart() }
        .onChange(of: model.colour.kind) { model.rememberChart() }
        .onChange(of: model.colour.chart) { model.rememberChart() }
    }
}

private struct Welcome: View {
    let model: AppModel
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.stack").font(.system(size: 52, weight: .light)).foregroundStyle(.secondary)
            Text(model.fuse.photoCount == 0 ? "Drop your raw photos here" : "\(model.fuse.photoCount) photos added").font(.title2)
            Text(model.fuse.photoCount == 0 ? "One bracket: the same view at different exposure times. A folder works too." : "Press Fuse on the right. The result opens here.")
                .foregroundStyle(.secondary)
            HStack {
                if let bracket = model.fuse.brackets.first(where: { !$0.photos.isEmpty }) {
                    Button("View a Photo") { model.view(bracket) }.buttonStyle(.borderedProminent)
                } else { Button("Choose Photos…") { model.panel = .fuse; model.choosePhotos() }.buttonStyle(.borderedProminent) }
                Button("Open an Image…") { model.chooseImage() }
            }.controlSize(.large)
        }
        .padding(40)
        .environment(\.colorScheme, .dark)
    }
}

/// Below the image: what is under the pointer, and how the image is shown.
private struct ViewBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            if let image = model.image {
                Button("Auto") { model.view.exposure = image.suggestedExposure }.help("Place the scene’s median at middle grey (⌘\\)")
                Slider(value: $model.view.exposure, in: image.exposures) { Text("Exposure") }
                    .labelsHidden().frame(minWidth: 90, maxWidth: 150)
                Text(String(format: "%+.1f EV", model.view.exposure)).monospacedDigit().frame(width: 62, alignment: .trailing)
                Picker("Channel", selection: $model.view.channel) {
                    Text("Colour").tag(-1)
                    ForEach(0..<3) { Text(["Red", "Green", "Blue"][$0]).tag($0) }
                }.labelsHidden().fixedSize()
                Toggle("HDR", isOn: $model.view.highDynamicRange).toggleStyle(.button)
                    .help("Show highlights brighter than white, as far as this screen can. Off clips them at white.")
                Spacer(minLength: 8)
                if let canvas = model.canvas { Reading(image: image, pointer: canvas.pointer) }
                Button("Fit") { model.canvas?.fit() }.help("Fit in window (⌘0)")
                Button("1:1") { model.canvas?.zoom(to: 1) }.help("Actual pixels (⌘1)")
                Text(String(format: "%.0f%%", model.view.zoom * 100)).monospacedDigit().frame(width: 48, alignment: .trailing).foregroundStyle(.secondary)
            } else { Text(" ") ; Spacer() }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(.bar)
    }

    private struct Reading: View {
        let image: LoadedImage
        let pointer: CanvasView.Pointer
        var body: some View {
            // The pointer may still be where a larger image was.
            if pointer.isInside && image.contains(row: pointer.row, col: pointer.col) {
                let c = image.rgb(row: pointer.row, col: pointer.col)
                Text(String("\(pointer.row), \(pointer.col)   R \(number(Double(c.x), 3))  G \(number(Double(c.y), 3))  B \(number(Double(c.z), 3))"))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    .help("Row, column and linear values under the pointer")
            }
        }
    }
}
