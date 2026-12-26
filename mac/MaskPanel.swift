import SwiftUI

struct MaskPanel: View {
    @Bindable var model: AppModel
    @State private var bracket: Bracket.ID?
    @State private var role = MaskRole.valid

    var body: some View {
        if model.image == nil {
            ContentUnavailableView("No Image", systemImage: "paintbrush.pointed", description: Text("Open an image of the scene first. A raw photo or a fused EXR both work; the mask gets its size."))
        } else {
            Form {
                Section {
                    HStack { Button("New Mask") { model.newMask() }; Button("Load…") { model.loadMask() } }
                } header: { Text("Mask") } footer: { Text("Orange is selected. A mask tells the fuse where a bracket can be trusted, or which area it should replace.") }
                if let mask = model.mask {
                    let _ = model.maskVersion  // The mask itself is not observed
                    Section("Paint") {
                        Picker("Tool", selection: $model.brush.tool) { ForEach(Mask.Tool.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                        Picker("Effect", selection: $model.brush.erase) { Text("Select").tag(false); Text("Erase").tag(true) }.pickerStyle(.segmented)
                        if model.brush.tool == .brush {
                            LabeledContent("Brush size") {
                                Slider(value: $model.brush.size, in: 1...1000)
                                Text("\(Int(model.brush.size)) px").monospacedDigit().frame(width: 58, alignment: .trailing)
                            }
                        }
                        HStack {
                            Button("Invert") { model.editMask("Invert") { $0.fillAll { 255 - $0 } } }
                            Button("Select All") { model.editMask("Select All") { $0.fillAll { _ in 255 } } }
                            Button("Clear") { model.editMask("Clear") { $0.fillAll { _ in 0 } } }
                        }
                        Text("Hold Shift and drag, or scroll with two fingers, to move the image. ⌘Z undoes.").font(.callout).foregroundStyle(.secondary)
                    }
                    Section("Use it") {
                        let chosen = model.fuse.brackets.first { $0.id == (bracket ?? model.lookedAt) } ?? model.fuse.brackets[0]
                        let roles = model.fuse.roles(for: chosen)
                        let role = roles.contains(role) ? role : .valid
                        if model.fuse.brackets.count > 1 {
                            Picker("Bracket", selection: Binding { chosen.id } set: { bracket = $0 }) { ForEach(model.fuse.brackets) { Text($0.name).tag($0.id) } }
                        }
                        Picker("As", selection: Binding { role } set: { self.role = $0 }) { ForEach(roles) { Text($0.label).tag($0) } }
                        Text(role.effect).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Use in Fuse") { model.useMask(for: chosen.id, as: role) }.buttonStyle(.borderedProminent)
                            .disabled(model.fuse.photoCount == 0 || mask.selected == 0)
                    }
                    Section("File") {
                        LabeledContent("Selected", value: String(format: "%.2f%%", 100 * Double(mask.selected) / Double(mask.width * mask.height)))
                        LabeledContent("File", value: mask.isSaved ? mask.url?.lastPathComponent ?? "None" : "Not saved yet")
                        Button("Save As…") { model.saveMask() }
                    }
                }
            }.formStyle(.grouped)
        }
    }
}
