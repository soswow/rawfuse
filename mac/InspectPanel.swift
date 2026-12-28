import SwiftUI

struct InspectPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        if let image = model.image {
            Form {
                Section("Image") { About(image: image) }
                Section(model.pixel.map { p in String("Pixel row \(p.row), col \(p.col)") } ?? String("Pixel")) {
                    if let pixel = model.pixel { PixelView(image: image, pixel: pixel) } else { Text("Click a pixel to read it.").foregroundStyle(.secondary) }
                }
                if model.pixel != nil { Section("How this pixel was made") { explanation(image) } }
                Section("Flags") {
                    if image.flags != nil {
                        ForEach(Flag.all) { flag in
                            Toggle(isOn: Binding { model.view.flagMask & (1 << UInt32(flag.id)) != 0 } set: { model.view.flagMask = $0 ? model.view.flagMask | (1 << UInt32(flag.id)) : model.view.flagMask & ~(1 << UInt32(flag.id)) }) {
                                HStack {
                                    RoundedRectangle(cornerRadius: 3).fill(Color(.sRGB, red: Double(flag.colour.x), green: Double(flag.colour.y), blue: Double(flag.colour.z))).frame(width: 14, height: 14)
                                    Text(flag.meaning)
                                }
                            }.toggleStyle(.checkbox).help(flag.name)
                        }
                    } else { Text("This file has no flags. Fuse with “Save noise, flags and sources too” to record them.").foregroundStyle(.secondary) }
                }
                if let warnings = image.report?.warnings, !warnings.isEmpty {
                    Section("Warnings from the fuse") { ForEach(Array(warnings.enumerated()), id: \.offset) { Text($0.element).font(.callout).textSelection(.enabled) } }
                }
            }.formStyle(.grouped)
        } else {
            ContentUnavailableView("No Image", systemImage: "eyedropper", description: Text("Open an image to look at its values, its flags and how each pixel was made."))
        }
    }

    @ViewBuilder private func explanation(_ image: LoadedImage) -> some View {
        if let explained = model.explanation { TraceView(explained: explained) }
        else if image.report?.command != nil {
            HStack {
                Button("Explain This Pixel") { model.explain() }.disabled(model.explaining)
                if model.explaining { ProgressView().controlSize(.small) }
                Text(model.explaining ? "Repeating the fuse, after any other…" : "Repeats the fuse, a few seconds").foregroundStyle(.secondary)
            }
        } else { Text("Pixels can be explained when the report of the fuse lies beside the image.").foregroundStyle(.secondary) }
    }
}

private struct About: View {
    let image: LoadedImage
    var body: some View {
        LabeledContent("Colours", value: ["ACES AP0, linear", "Camera RGB, linear", "Unknown, shown as they are"][image.space == .aces ? 0 : image.space == .camera ? 1 : 2])
        if let report = image.report {
            LabeledContent("Camera", value: "\(report.make) \(report.model)")
            LabeledContent("Made from", value: "\(report.inputs.count) photo\(report.inputs.count == 1 ? "" : "s")" + (report.groups.count > 1 ? " in \(report.groups.count) brackets" : ""))
            if report.groups.count > 1 { ForEach(Array(report.groups.enumerated()), id: \.offset) { BracketResult(group: $0.element, total: report.width * report.height) } }
            if let wb = report.whiteBalance { LabeledContent("White balance", value: wb.method) }
            if let matrix = report.matrix { LabeledContent("Matrix", value: [matrix.resolved ?? matrix.method, matrix.illuminant].compactMap { $0 }.joined(separator: ", ")) }
            if let fringes = report.chromaticAberration { LabeledContent("Colour fringes", value: fringes.text) }
            if let scale = report.normalize { LabeledContent("Scale", value: scale) }
        }
    }
}

/// What one bracket gave to the result, and how strong its filter was.
private struct BracketResult: View {
    let group: Report.Group
    let total: Int

    private func share(_ percent: Double) -> String { percent > 0 && percent < 0.01 ? "under 0.01%" : String(format: percent < 10 ? "%.2f%%" : "%.0f%%", percent) }

    var body: some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                if let sites = group.measuredSites { Text("\(sites.formatted()) pixels, " + share(100 * Double(sites) / Double(total))) }
                if let ev = group.ev, max(ev.r, ev.g, ev.b) > 0 {
                    Text(String(format: "Filter: R %.2f  G %.2f  B %.2f stops", ev.r, ev.g, ev.b))
                    if let reference = group.calibrationReference, !reference.isEmpty { Text("measured against “\(reference)”").font(.callout) }
                }
            }.monospacedDigit()
        } label: { Text("   " + group.name) }
        if group.calibration?.isUneven == true {
            Label("This filter does not have one strength over the image, so “\(group.name)” is probably at the wrong brightness. If the filter covers only part of the view, mark that part as its “\(MaskRole.valid.label)” and fuse again.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PixelView: View {
    let image: LoadedImage
    let pixel: PixelReading
    var body: some View {
        Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 5) {
            GridRow { Text(""); ForEach(["R", "G", "B"], id: \.self) { Text($0).bold() } }
            row("Value", pixel.rgb.map { number($0, 5) })
            row("Stops over 0.18", pixel.rgb.map { $0 > 0 ? String(format: "%+.2f", log2($0 / 0.18)) : "–" })
            if let noise = pixel.noise { row("Noise ±", noise.map { number($0, 2) }) }
        }.monospacedDigit().textSelection(.enabled)
        if let white = image.report?.whiteLuminance, image.space == .aces {
            let v = pixel.rgb
            LabeledContent("Luminance", value: "\(number((0.3439664498 * v[0] + 0.7281660966 * v[1] - 0.0721325464 * v[2]) * white, 4)) cd/m²")
        }
        if let source { LabeledContent("From", value: source) }
        if let frames = pixel.values["frames"] { LabeledContent("Photos used", value: number(frames)) }
        if image.flags != nil { LabeledContent("Flags") { Text(pixel.flags.isEmpty ? "None" : pixel.flags.map(\.meaning).joined(separator: "\n")).multilineTextAlignment(.trailing) } }
    }

    private var source: String? {
        guard let value = pixel.values["source"].map(Int.init) else { return nil }
        if value == 0 { return "None" }
        if value == 65535 { return "Several brackets" }
        guard let groups = image.report?.groups, groups.indices.contains(value - 1) else { return "Bracket \(value)" }
        return groups[value - 1].name
    }

    private func row(_ name: String, _ values: [String]) -> some View {
        GridRow { Text(name).foregroundStyle(.secondary).fixedSize().gridColumnAlignment(.leading); ForEach(values.indices, id: \.self) { Text(values[$0]) } }
    }
}

/// The path from the raw values to the output, step by step.
private struct TraceView: View {
    let explained: Explanation

    private var t: Trace { explained.trace }
    private func rgb(_ v: [Double]) -> String { zip("RGB", v).map { "\($0) \(number($1))" }.joined(separator: "   ") }

    var body: some View {
        let curved = t.groups.contains { $0.frames.contains { ($0.response ?? 1) != 1 } }
        let report = explained.report, site = ["R": "red", "G": "green", "B": "blue"][t.siteColour] ?? t.siteColour
        if !explained.matchesImage {
            Label("Repeating the fuse gave another value here. The raw files, masks or program changed since this image was made.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
        Step(1, "Read \(site) from every photo", "This is a \(site) site of the \(report.cfa) mosaic. Signal = (raw − black) ÷ (white − black)\(curved ? " ÷ response, what the sensor reads too high at that level" : ""). Rate = signal ÷ exposure, so all photos should agree on it.") {
            ForEach(Array(t.groups.enumerated()), id: \.offset) { _, group in
                Text(group.name + (group.used ? "" : " (not used here)")).bold()
                ScrollView(.horizontal) { frames(group, curved: curved) }
                Text(summary(group))
            }
        }
        Step(2, "Flat field") {
            Text("\(number(t.composite.value)) × \(number(t.flatFieldGain)) = \(number((t.composite.value ?? .nan) * t.flatFieldGain))")
            if let shift = t.chromaticShift, shift.contains(where: { $0 != 0 }), let aligned = t.aligned {
                Text("Colour fringes: the lens puts this point’s \(site) \(number(shift[0], 3)) rows, \(number(shift[1], 3)) columns away. Corrected: \(number(aligned.value))")
            }
        }
        Step(3, t.neighbours == nil ? "All three colours merged here" : "Demosaic (\(report.demosaic ?? "?"))", t.neighbours == nil ? nil : "The other two colours come from the neighbours.") { Text(rgb(t.cameraRgb)) }
        if report.space == "aces-ap0", let wb = report.whiteBalance?.multipliers, let matrix = report.matrix, let m = matrix.values {
            let balanced = zip(t.cameraRgb, wb).map(*)
            Step(4, "White balance (\(report.whiteBalance?.method ?? ""))") { Text("× \(rgb(wb))\n= \(rgb(balanced))") }
            Step(5, "Matrix to ACES (\([matrix.resolved ?? matrix.method, matrix.illuminant].compactMap { $0 }.joined(separator: ", ")))") {
                Text(m.indices.map { i in
                    let terms = zip(m[i], balanced).enumerated().map { k, pair in
                        (k == 0 ? (pair.0 < 0 ? "−" : "") : pair.0 < 0 ? " − " : " + ") + "\(number(abs(pair.0), 4))·\(number(pair.1, 4))"
                    }.joined()
                    return "\(["R", "G", "B"][i]) = \(terms) = \(number(zip(m[i], balanced).map(*).reduce(0, +)))"
                }.joined(separator: "\n"))
            }
        }
        Step(report.space == "aces-ap0" ? 6 : 4, "Output scale (\(report.normalize ?? "?"))") { Text("× \(number(t.scale))\n= \(rgb(t.outputRgb))") }
    }

    private func frames(_ group: Trace.Group, curved: Bool) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 3) {
            GridRow { ForEach(["photo", "raw"] + (curved ? ["response"] : []) + ["exposure s", "signal", "rate", "±", "weight"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
            ForEach(group.frames, id: \.input) { f in
                GridRow {
                    Text("#\(f.input)" + (f.state == "usable" ? "" : " \(f.state)")).gridColumnAlignment(.leading)
                    Text(f.interpolated ? "moved" : number(f.raw))
                    if curved { Text(number(f.response ?? 1, 4)) }
                    Text(number(f.exposure, 4))
                    Text(number(f.fraction, 4))
                    Text(number(f.rate, 5))
                    Text(number(f.sigma, 2))
                    Text(f.weight > 0 ? String(format: "%.1f%%", 100 * f.weight) : "–")
                        .background(alignment: .trailing) { Rectangle().fill(.tint.opacity(0.3)).frame(width: 50 * f.weight) }
                }.foregroundStyle(f.weight > 0 ? .primary : .tertiary)
            }
        }
    }

    private func summary(_ g: Trace.Group) -> String {
        let value = g.merged.value ?? 0
        var text = g.frames.contains { $0.weight > 0 } ? "Weighted mean: \(number(value)) ± \(number(g.merged.sigma, 2))" : value > 0 ? "No clean reading; at least \(number(value))" : "Nothing usable here."
        if g.used && (g.gain != 1 || g.offset != 0) { text += "\n× \(number(g.gain)) for the filter − \(number(g.offset)) glare offset = \(number(value * g.gain - g.offset))" }
        if let share = g.share, share > 0, share < 1 { text += "\n\(number(100 * share, 3))% of the blend at a soft edge" }
        return text
    }

    private struct Step<Content: View>: View {
        let index: Int, title: String, note: String?, content: Content
        init(_ index: Int, _ title: String, _ note: String? = nil, @ViewBuilder content: () -> Content) {
            (self.index, self.title, self.note, self.content) = (index, title, note, content())
        }
        var body: some View {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(index). \(title)").font(.headline)
                if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
                Group { content }.font(.caption.monospacedDigit()).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
