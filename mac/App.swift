import SwiftUI

@main struct RawfuseApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate

    var body: some Scene {
        Window("Rawfuse", id: "main") {
            ContentView(model: delegate.model)
                .frame(minWidth: 820, minHeight: 520)
        }
        .defaultSize(width: 1320, height: 860)
        .commands { Menus(model: delegate.model) }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    @MainActor let model = AppModel()

    func application(_ application: NSApplication, open urls: [URL]) { model.receive(urls) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { model.mayQuit ? .terminateNow : .terminateCancel }
    func applicationWillTerminate(_ notification: Notification) { model.cleanUp() }
}

private struct Menus: Commands {
    @Bindable var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Image…") { model.chooseImage() }.keyboardShortcut("o")
            Button("Open Brackets…") { model.openBrackets() }
            Button("Add Photos…") { model.choosePhotos() }.keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save Mask…") { model.saveMask() }.keyboardShortcut("s").disabled(model.mask == nil)
            Button("Show Image in Finder") { model.image.map { NSWorkspace.shared.activateFileViewerSelecting([$0.url]) } }.disabled(model.image == nil)
        }
        CommandGroup(before: .toolbar) {
            ForEach(Array(Panel.allCases.enumerated()), id: \.element) { index, panel in
                Button(panel.rawValue) { model.panel = panel }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
            }
            Divider()
            Group {
                Button("Fit in Window") { model.canvas?.fit() }.keyboardShortcut("0")
                Button("Actual Pixels") { model.canvas?.zoom(to: 1) }.keyboardShortcut("1")
                Button("Zoom In") { model.canvas?.zoom(by: 1.5) }.keyboardShortcut("+")
                Button("Zoom Out") { model.canvas?.zoom(by: 1 / 1.5) }.keyboardShortcut("-")
                Divider()
                Button("Brighter") { model.view.exposure += 0.5 }.keyboardShortcut("]")
                Button("Darker") { model.view.exposure -= 0.5 }.keyboardShortcut("[")
                Button("Automatic Exposure") { model.view.exposure = model.image?.suggestedExposure ?? 0 }.keyboardShortcut("\\")
            }.disabled(model.image == nil)
            Toggle("Show Highlights in HDR", isOn: $model.view.highDynamicRange)
            Divider()
        }
        CommandMenu("Fuse") {
            Button("Start Fuse") { model.panel = .fuse; model.startFuse() }.keyboardShortcut("r").disabled(!model.canFuse)
            Button("Stop") { model.cancel() }.keyboardShortcut(".").disabled(model.job?.state != .running)
            Divider()
            Button("Add Bracket") { model.panel = .fuse; model.fuse.addBracket() }
        }
    }
}
