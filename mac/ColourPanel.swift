import SwiftUI

struct ColourPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        if let image = model.image {
            Form {
                Section {
                    if image.space == .aces { corners }
                    else { Label("This image is not in ACES. Fuse the chart with Colours set to ACES AP0.", systemImage: "exclamationmark.triangle") }
                } header: { Text("Chart") } footer: { Text("Zoom in on the chart first: pinch, or double-tap with two fingers. Go by the colours; the chart may lie any way round. If the patches look washed out, lower the exposure below the image. Compares a photographed 24-patch chart with its reference and gives the difference (ΔE00) per patch. Around 1 is barely visible.") }
                if image.space == .aces {
                    Section("Reference") { reference }
                    if let result = model.colour.result { Result(model: model, result: result) }
                }
            }.formStyle(.grouped)
        } else {
            ContentUnavailableView("No Image", systemImage: "swatchpalette", description: Text("Open the fused photograph of a colour chart first."))
        }
    }

    @ViewBuilder private var corners: some View {
        Picker("Chart", selection: $model.colour.kind) { ForEach(ColourSetup.Chart.allCases, id: \.self) { Text($0.name).tag($0) } }
            .onChange(of: model.colour.kind) { model.colour.result = nil }
        let marked = model.colour.corners.count
        Text(marked < 4 ? "Click the centre of the \(model.colour.kind.corners[marked]), \(marked + 1) of 4." : "Every box must lie inside its patch. Drag a corner to move it. If a fisheye lens bows the chart, drag the ring in the middle until the boxes are centred.")
        if marked > 0 {
            HStack {
                Button("Undo Last") { model.colour.corners.removeLast(); (model.colour.bend, model.colour.result) = (.zero, nil) }
                Button("Start Over") { model.colour.startOver() }
                if model.colour.bend != .zero { Button("Remove Bend") { (model.colour.bend, model.colour.result) = (.zero, nil); model.rememberChart() } }
            }
        }
        if marked == 4 {
            LabeledContent("Box size") {
                Slider(value: Binding { model.colour.boxSize } set: {
                    let size = $0.rounded()
                    if size != model.colour.boxSize { (model.colour.boxSize, model.colour.result) = (size, nil) }
                }, in: ChartGrid.boxSizes)
                Text("\(Int(model.colour.boxSize.rounded()))%").monospacedDigit().frame(width: 58, alignment: .trailing)
            }.help("How wide the measured boxes are, compared with the distance between patches. Make them smaller to keep clear of a shadow or the edge of a patch.")
        }
    }

    @ViewBuilder private var reference: some View {
        if model.colour.kind == .file {
            LabeledContent("Patches") {
                Text(model.colour.chart?.lastPathComponent ?? "None").lineLimit(1).truncationMode(.middle)
                Button("CSV…") { if let url = model.chooseFile("Measured patch reflectances", ["csv"]) { model.colour.chart = url } }.help("Use your own measured patch reflectances")
            }
            Picker("Light", selection: $model.colour.light) {
                Text("As the image assumed").tag(ColourSetup.Light.image)
                Text("Named").tag(ColourSetup.Light.named)
                Text("My measured spectrum").tag(ColourSetup.Light.file)
            }
            if model.colour.light == .named { TextField("Name", text: $model.colour.lightName, prompt: Text("D55 or 3200K")) }
            if model.colour.light == .file {
                LabeledContent("Spectrum") {
                    Text(model.colour.lightFile?.lastPathComponent ?? "None")
                    Button("CSV…") { if let url = model.chooseFile("Light spectrum", ["csv"]) { model.colour.lightFile = url } }
                }
                TextField("Row in the file", text: $model.colour.lightRow)
            }
        }
        TextField("Lux at the chart", text: $model.colour.lux, prompt: Text("optional")).help("Gives the constant for cd/m² output")
        HStack {
            Button("Measure") { model.measureColour() }.buttonStyle(.borderedProminent)
                .disabled(model.colour.measuring || model.colour.measurementArguments == nil)
            if model.colour.measuring { ProgressView().controlSize(.small) }
        }
    }

    private struct Result: View {
        let model: AppModel
        let result: ColourResult
        var body: some View {
            if let suggestion = result.suggestion, let kind = ColourSetup.Chart(rawValue: suggestion.chart) {
                Section {
                    Label(kind == model.colour.kind ? "The corners seem to be marked in another order." : "This looks like a \(kind.name).", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Button("Measure It That Way") {
                        model.colour.kind = kind
                        model.colour.corners = suggestion.corners.map { CGPoint(x: $0[1] + 0.5, y: $0[0] + 0.5) }
                        model.measureColour()
                    }
                }
            }
            Section {
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 5) {
                    GridRow { Text("ΔE00"); Text("mean"); Text("median"); Text("worst") }.foregroundStyle(.secondary)
                    row("As rendered", result.summary.asRendered)
                    row("Greys made neutral", result.summary.withGreysMadeNeutral)
                    if let clean = result.summary.andGlareRemoved { row("And glare removed", clean) }
                }.monospacedDigit()
                if result.suggestion == nil, let glare = result.glare {
                    LabeledContent("Glare on the chart", value: String(format: "%.1f%% of white", 100 * glare[1]))
                }
                if result.suggestion == nil, let white = result.whiteBalance {
                    LabeledContent("White for this light") {
                        Text(white.map { String(format: "%.3f", $0) }.joined(separator: ", ")).textSelection(.enabled)
                        Button("Use in Fuse") {
                            model.fuse.white = .custom
                            model.fuse.whiteText = white.map { String(format: "%.4f", $0) }.joined(separator: ",")
                            model.panel = .fuse
                        }
                    }
                }
                if result.suggestion == nil, let brightness = result.brightness.map({ String(format: "%.4g", $0) }) {
                    LabeledContent("Brightness for this light") {
                        Text(brightness).textSelection(.enabled)
                        Button("Use in Fuse") {
                            model.fuse.brightness = .custom
                            model.fuse.brightnessText = brightness
                            model.panel = .fuse
                        }
                    }.help("With this number, a surface that reflects all light has the value 1 in the image")
                }
                if let constant = result.luminanceConstant {
                    LabeledContent("Luminance constant") {
                        Text(String(format: "%.3f", constant))
                        Button("Use in Fuse") {
                            model.fuse.brightness = .luminance
                            model.fuse.luminanceConstant = String(format: "%.4f", constant)
                            model.panel = .fuse
                        }
                    }
                }
            } header: { Text("Result") } footer: { Text("If the first row is much larger than the second, the white balance is off. If the second is much larger than the third, the chart mirrors something bright. A large third row means the light or the matrix.") }
            Section {
                ForEach(result.patches) { patch in
                    HStack {
                        HStack(spacing: 0) { swatch(patch.referenceSrgb); swatch(patch.measuredSrgb) }.clipShape(.rect(cornerRadius: 3))
                        Text(patch.patch)
                        if !patch.notes.isEmpty { Text(patch.notes.joined(separator: ", ")).font(.caption).foregroundStyle(.orange) }
                        Spacer()
                        Text(String(format: "%.2f", patch.deltaE2000)).monospacedDigit()
                        Text(String(format: "%.2f", patch.deltaE2000GreysBalanced)).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                    }
                }
            } header: { Text("Patches: reference and image, ΔE00, greys neutral") } footer: { Text("Reference: \(result.reference). Check that every box sits inside its patch.") }
        }

        private func swatch(_ v: [Double]) -> some View { Color(.sRGB, red: v[0], green: v[1], blue: v[2]).frame(width: 24, height: 18) }
        private func row(_ name: String, _ r: ColourResult.Summary.Row) -> some View {
            GridRow { Text(name).gridColumnAlignment(.leading); ForEach([r.mean, r.median, r.max].indices, id: \.self) { Text(String(format: "%.2f", [r.mean, r.median, r.max][$0])) } }
        }
    }
}
