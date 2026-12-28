import SwiftUI

struct MaskPanel: View {
    @Bindable var model: AppModel
    static let brushSizes = 1.0...1000.0, feathers = 0.0...500.0

    var body: some View {
        if model.image == nil {
            ContentUnavailableView(model.busy == nil ? "No Image" : "Opening…", systemImage: "paintbrush.pointed", description: Text("A mask is painted over a photo of the scene, or over a fused EXR. Add photos in Fuse, or open an image."))
        } else {
            Form {
                let (chosen, role) = model.maskTarget, roles = model.fuse.roles(for: chosen)
                Section {
                    if model.fuse.brackets.count > 1 {
                        Picker("Bracket", selection: Binding { chosen.id } set: { id in
                            guard let bracket = model.fuse.brackets.first(where: { $0.id == id }) else { return }
                            if model.hasUnsavedMask { model.maskBracket = id } else { model.aimMask(at: bracket); model.showBracketMask() }
                        }) { ForEach(model.fuse.brackets) { Text($0.name).tag($0.id) } }
                    }
                    Picker("Used as", selection: Binding { role } set: { model.maskRole = $0; model.showBracketMask() }) {
                        ForEach(roles) { Text(chosen.masks[$0] == nil ? $0.label : "\($0.label) (has a mask)").tag($0) }
                    }
                    Text(role.effect).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if model.mask == nil { Text(chosen.masks[role] == nil ? "There is no such mask yet." : "The mask does not fit this image.").foregroundStyle(.secondary) }
                    if role.canFeather && (model.mask != nil || chosen.masks[role] != nil), let index = model.fuse.brackets.firstIndex(where: { $0.id == chosen.id }) {
                        FeatherWidth(feather: $model.fuse.brackets[index].feather)
                    }
                    HStack { Button("New Mask") { model.newMask() }; Button("Load…") { model.loadMask() } }
                } header: { Text("Mask") } footer: { Text("Orange is selected; where it is weaker, the bracket is mixed with the others. A mask tells the fuse where a bracket can be trusted, or which area it should replace.") }
                if let mask = model.mask {
                    let _ = model.maskVersion  // The mask itself is not observed
                    Section("Paint") {
                        Tools(model: model)
                        HStack {
                            Button("Invert") { model.editMask("Invert") { $0.fillAll { 255 - $0 } } }
                            Button("Select All") { model.editMask("Select All") { $0.fillAll { _ in 255 } } }
                            Button("Clear") { model.editMask("Clear") { $0.fillAll { _ in 0 } } }
                        }
                        Text("Hold Space and drag to move the image, also in the middle of a shape. The middle mouse button and two fingers on a trackpad move it too. ⇧ and the scroll wheel change the feather, ⌘ and the wheel the brush’s size. ⌘Z undoes.").font(.callout).foregroundStyle(.secondary)
                    }
                    Section("File") {
                        LabeledContent("Selected", value: String(format: "%.2f%%", 100 * Double(mask.selected) / Double(mask.width * mask.height)))
                        LabeledContent("File", value: mask.url.map { $0.lastPathComponent + (mask.isSaved ? "" : ", edited") } ?? (mask.isSaved ? "None" : "Not saved yet"))
                        let isUsed = mask.url != nil && chosen.masks[role] == mask.url
                        if !mask.isSaved && model.fuse.uses(of: mask.url) > 1 {
                            Text("This file is used in more than one place. Save changes it for all of them.").font(.callout).foregroundStyle(.secondary)
                        }
                        HStack {
                            if isUsed {
                                Button("Save") { model.saveMask() }.buttonStyle(.borderedProminent).disabled(mask.isSaved)
                                    .help("Save the changes to the same file, which “\(chosen.name)” uses (⌘S)")
                            } else {
                                Button("Use in Fuse") { model.useMask(for: chosen.id, as: role) }.buttonStyle(.borderedProminent)
                                    .disabled(model.fuse.photoCount == 0 || mask.selected == 0)
                                    .help("Save the mask and give it to “\(chosen.name)” as its \(role.label.lowercased())")
                                if mask.saveURL != nil { Button("Save") { model.saveMask() }.disabled(mask.isSaved).help("Save the changes to the same file (⌘S)") }
                            }
                            Button("Save As…") { model.saveMaskAs() }
                        }
                    }
                }
            }.formStyle(.grouped)
        }
    }
}

/// How softly a bracket ends at the edge of its masks.
struct FeatherWidth: View {
    @Binding var feather: Double

    var body: some View {
        LabeledContent("Feather all edges") {
            Slider(value: Binding { feather } set: { feather = $0.rounded() }, in: 0...max(300, feather))
            Text("\(Int(feather)) px").monospacedDigit().frame(width: 58, alignment: .trailing)
        }.help("The bracket fades in over this many pixels inside the edge of its area, instead of starting there at once. Paint the edge just clear of what is in the way: the fade never goes past it. For one soft edge, paint it with a feathered brush instead.")
    }
}

/// Segmented controls take another width when they are laid out again, so theirs is fixed.
/// Apart from the size, which changes with every step of its slider.
private struct Tools: View {
    @Bindable var model: AppModel

    var body: some View {
        Picker("Tool", selection: $model.brush.tool) { ForEach(Mask.Tool.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
            .pickerStyle(.segmented).labelsHidden().buttonSizing(.flexible).frame(width: 340)
        LabeledContent("Effect") {
            Picker("Effect", selection: $model.brush.erase) { Text("Select").tag(false); Text("Erase").tag(true) }
                .pickerStyle(.segmented).labelsHidden().buttonSizing(.flexible).frame(width: 130)
        }
        if model.brush.tool == .brush { BrushSize(model: model) } else { ShapeFeather(model: model) }
    }
}

private struct ShapeFeather: View {
    @Bindable var model: AppModel

    var body: some View {
        LabeledContent("Feather") {
            Slider(value: $model.shapeFeather, in: MaskPanel.feathers)
            Text("\(Int(model.shapeFeather.rounded())) px").monospacedDigit().frame(width: 58, alignment: .trailing)
        }.help("The shape fades in over this many pixels inside the outline you draw. Nothing outside the outline changes.")
    }
}

private struct BrushSize: View {
    @Bindable var model: AppModel

    var body: some View {
        LabeledContent("Brush size") {
            Slider(value: $model.brushSize, in: MaskPanel.brushSizes)
            Text("\(Int(model.brushSize)) px").monospacedDigit().frame(width: 58, alignment: .trailing)
        }
        LabeledContent("Feather") {
            Slider(value: Binding { model.brushFeather } set: { model.brushFeather = ($0 * 100).rounded() / 100 }, in: 0...1)
            Text("\(Int((model.brushFeather * 100).rounded()))%").monospacedDigit().frame(width: 58, alignment: .trailing)
        }.help("How much of the brush fades out towards its edge. It paints fully inside the dashed circle.")
    }
}
