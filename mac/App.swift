import SwiftUI

@main struct RawfuseApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Rawfuse", id: "stack") {
            StackWindow().frame(minWidth: 820, minHeight: 520)
        }
        .defaultSize(width: 1320, height: 860)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])  // The delegate opens files
        .commands { Menus() }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) { Stacks.shared.receive(urls) }
    /// SwiftUI opens no first window when the app is started by opening files.
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { Stacks.shared.openNext() }
        Task.detached(priority: .utility) { AppModel.clearLeftovers() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { Stacks.shared.mayQuit ? .terminateNow : .terminateCancel }
    func applicationWillTerminate(_ notification: Notification) { Stacks.shared.models.forEach { $0.close() } }
}

extension FocusedValues {
    @Entry var stack: AppModel?
}

private struct StackWindow: View {
    @State private var model: AppModel?

    var body: some View {
        if let model {
            ContentView(model: model)
                .focusedSceneValue(\.stack, model)
        } else {
            Color.clear.onAppear { model = Stacks.shared.add() }
        }
    }
}

/// The commands act on the window in front.
private struct Menus: Commands {
    @FocusedValue(\.stack) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let model = model
        let _ = Stacks.shared.newWindow = { [openWindow] in openWindow(id: "stack") }  // The menus exist before any window
        CommandGroup(replacing: .newItem) {
            Button("New Window") { openWindow(id: "stack") }.keyboardShortcut("n")
            Button("New Tab") { Stacks.shared.open([[]], besides: model, selecting: true) }.keyboardShortcut("t").disabled(model == nil)
            Divider()
            Group {
                Button("Open Image…") { model?.chooseImage() }.keyboardShortcut("o")
                Button("Open Project…") { model?.openProject() }
                Button("Add Photos…") { model?.choosePhotos() }.keyboardShortcut("o", modifiers: [.command, .shift])
            }.disabled(model == nil)
        }
        CommandGroup(after: .saveItem) {
            Button("Save") { model?.save() }.keyboardShortcut("s").disabled(model?.canSave != true)
            Button("Save Mask As…") { model?.saveMaskAs() }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(model?.mask == nil)
            Button("Show Image in Finder") { model?.image.map { NSWorkspace.shared.activateFileViewerSelecting([$0.url]) } }.disabled(model?.image == nil)
        }
        CommandGroup(before: .toolbar) {
            ForEach(Array(Panel.allCases.enumerated()), id: \.element) { index, panel in
                Button(panel.rawValue) { model?.panel = panel }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
            }.disabled(model == nil)
            Divider()
            Group {
                Button("Fit in Window") { model?.canvas?.fit() }.keyboardShortcut("0")
                Button("Actual Pixels") { model?.canvas?.zoom(to: 1) }.keyboardShortcut("1")
                Button("Zoom In") { model?.canvas?.zoom(by: 1.5) }.keyboardShortcut("+")
                Button("Zoom Out") { model?.canvas?.zoom(by: 1 / 1.5) }.keyboardShortcut("-")
                Divider()
                Button("Brighter") { model?.view.exposure += 0.5 }.keyboardShortcut("]")
                Button("Darker") { model?.view.exposure -= 0.5 }.keyboardShortcut("[")
                Button("Automatic Exposure") { model?.view.exposure = model?.image?.suggestedExposure ?? 0 }.keyboardShortcut("\\")
            }.disabled(model?.image == nil)
            Toggle("Show Highlights in HDR", isOn: Binding { model?.view.highDynamicRange ?? true } set: { model?.view.highDynamicRange = $0 }).disabled(model == nil)
            Divider()
        }
        CommandMenu("Fuse") {
            Button("Start Fuse") { model?.panel = .fuse; model?.startFuse() }.keyboardShortcut("r").disabled(model?.canFuse != true)
            Button("Fuse All Windows") { Stacks.shared.fuseAll() }.keyboardShortcut("r", modifiers: [.command, .option]).disabled(Stacks.shared.waitingToFuse.isEmpty)
            Button("Stop") { model?.cancel() }.keyboardShortcut(".").disabled(model?.job?.canStop != true)
            Divider()
            Button("Add Bracket") { model?.panel = .fuse; model?.fuse.addBracket() }.disabled(model == nil)
        }
        CommandGroup(replacing: .help) {
            Link("Rawfuse Help", destination: URL(string: "https://soswow.github.io/rawfuse/")!).keyboardShortcut("?")
        }
    }
}
