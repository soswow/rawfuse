import SwiftUI

struct ColourPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        if let image = model.image {
            Form {
                Section {
                    if image.space == .aces { corners }
                    else { Label("This image is not in ACES. Fuse the chart with Colours set to ACES AP0.", systemImage: "exclamationmark.triangle") }
                } header: { Text("Chart") } footer: { Text("Compares a photographed 24-patch chart with its reference and gives the difference (ΔE00) per patch. Around 1 is barely visible.") }
                if image.space == .aces {
                    Section("Reference") { reference }
                    if let result = model.colour.result { Result(model: model, result: result) }
                }
            }.formStyle(.grouped)
        } else {
            ContentUnavailableView("No Image", systemImage: "swatchpalette", description: Text("Open the fused photograph of a ColorChecker first."))
        }
    }

    @ViewBuilder private var corners: some View {
        let marked = model.colour.corners.count
        Text(marked < 4 ? "Click the centre of the \(ColourSetup.cornerNames[marked]) patch, as the chart is printed (\(marked + 1) of 4)." : "All four corners are marked.")
        if marked > 0 {
            HStack {
                Button("Undo Last") { model.colour.corners.removeLast(); model.colour.result = nil }
                Button("Start Over") { model.colour.corners = []; model.colour.result = nil }
            }
        }
    }

    @ViewBuilder private var reference: some View {
        LabeledContent("Chart") {
            Text(model.colour.chart?.lastPathComponent ?? "ColorChecker Classic, published").lineLimit(1).truncationMode(.middle)
            if model.colour.chart != nil { Button("Clear") { model.colour.chart = nil } }
            Button("CSV…") { if let url = model.chooseFile("Measured patch reflectances", ["csv"]) { model.colour.chart = url } }.help("Use your own measured patch reflectances")
        }
        if model.colour.chart != nil {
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
                .disabled(model.colour.corners.count < 4 || model.colour.measuring || (model.colour.chart != nil && (model.colour.light == .named && model.colour.lightName.isEmpty || model.colour.light == .file && model.colour.lightFile == nil)))
            if model.colour.measuring { ProgressView().controlSize(.small) }
        }
    }

    private struct Result: View {
        let model: AppModel
        let result: ColourResult
        var body: some View {
            Section {
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 5) {
                    GridRow { Text("ΔE00"); Text("mean"); Text("median"); Text("worst") }.foregroundStyle(.secondary)
                    row("As rendered", result.summary.asRendered)
                    row("Greys made neutral", result.summary.withGreysMadeNeutral)
                }.monospacedDigit()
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
            } header: { Text("Result") } footer: { Text("If only the second row is small, the white balance is off. If both are large, look at the light, glare or the matrix.") }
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
