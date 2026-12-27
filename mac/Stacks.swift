import AppKit
import Observation

/// The open windows. Each holds one stack, and windows can be tabs of each other.
@MainActor @Observable final class Stacks {
    static let shared = Stacks()

    private(set) var models: [AppModel] = []
    /// Asks SwiftUI for a new window, which then calls `add`.
    @ObservationIgnored var newWindow: (() -> Void)?
    /// A window to open: what it will show, whose tab it becomes (the latest window's if nil),
    /// and whether it comes to the front.
    private struct Next { let urls: [URL], host: AppModel?, isSelected: Bool }
    @ObservationIgnored private var pending: [Next] = []
    @ObservationIgnored private var isOpening = false  // A new window was asked for
    @ObservationIgnored private var hosts: [ObjectIdentifier: (model: AppModel, isSelected: Bool)] = [:]

    /// The model of a new window.
    func add() -> AppModel {
        isOpening = false
        let model = AppModel(), latest = models.last
        models.append(model)
        if !pending.isEmpty {
            let next = pending.removeFirst()
            if let host = next.host ?? latest { hosts[ObjectIdentifier(model)] = (host, next.isSelected) }
            if !next.urls.isEmpty { model.receive(next.urls) }
            DispatchQueue.main.async { self.openNext() }  // Windows open one by one, to keep their order
        }
        return model
    }

    func openNext() {
        guard !pending.isEmpty, !isOpening, let newWindow else { return }
        isOpening = true
        newWindow()
    }

    /// Opens a tab for each list of files, in the window of `host`. `selecting` brings the
    /// first of them to the front.
    func open(_ stacks: [[URL]], besides host: AppModel?, selecting: Bool = false) {
        pending += stacks.enumerated().map { Next(urls: $1, host: host, isSelected: selecting && $0 == 0) }
        openNext()
    }

    /// Files opened from the Finder or dropped on the Dock icon.
    func receive(_ urls: [URL]) {
        var stacks = FuseSetup.stacks(in: urls)
        let front = models.first { $0.window?.isKeyWindow == true } ?? models.last, isFree = front?.isEmpty != false
        if let front, isFree, !stacks.isEmpty { front.receive(stacks.removeFirst()) }
        open(stacks, besides: front, selecting: !isFree)
    }

    /// Called once the window of a model exists.
    func attach(_ model: AppModel, to window: NSWindow) {
        guard model.window !== window else { return }
        model.window = window
        // SwiftUI sets its delegate after the view, so take its place a little later.
        DispatchQueue.main.async { model.closeGuard = CloseGuard(model, window) }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak model] _ in
            MainActor.assumeIsolated {
                guard let model else { return }
                model.close()
                self?.models.removeAll { $0 === model }
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak model] _ in
            // New tabs are in front for a moment while they open.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { model?.viewFirst() } }
        }
        guard let (hostModel, isSelected) = hosts.removeValue(forKey: ObjectIdentifier(model)), let host = hostModel.window else { return }
        DispatchQueue.main.async {  // Not while SwiftUI is still setting the window up
            let shown = host.tabGroup?.selectedWindow ?? host
            (host.tabGroup?.windows.last ?? host).addTabbedWindow(window, ordered: .above)
            (isSelected ? window : shown).makeKeyAndOrderFront(nil)
        }
    }

    var waitingToFuse: [AppModel] { models.filter(\.needsFuse) }
    func fuseAll() { for model in waitingToFuse { model.startFuse() } }

    var mayQuit: Bool {
        guard let alert = Self.alert("Quit Rawfuse?", "Quit", models) else { return true }
        return Self.mayEnd(alert.runModal(), models)
    }

    /// Asks before something would be lost: to save it first, or to go on without. Nil if nothing is.
    static func alert(_ question: String, _ action: String, _ models: [AppModel]) -> NSAlert? {
        let fuses = models.count(where: \.isFusing), masks = models.count(where: \.hasUnsavedMask), projects = models.count(where: \.hasUnsavedProject)
        guard fuses + masks + projects > 0 else { return nil }
        let alert = NSAlert(), canSave = masks + projects > 0
        alert.messageText = question
        alert.informativeText = loss(fuses: fuses, masks: masks, projects: projects)
        if canSave { alert.addButton(withTitle: "Save and \(action)").tag = NSApplication.ModalResponse.continue.rawValue }
        let plain = alert.addButton(withTitle: canSave ? "\(action) Without Saving" : action)
        plain.tag = NSApplication.ModalResponse.OK.rawValue
        plain.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").tag = NSApplication.ModalResponse.cancel.rawValue
        return alert
    }

    /// Does what was answered. False: stay.
    static func mayEnd(_ answer: NSApplication.ModalResponse, _ models: [AppModel]) -> Bool {
        switch answer {
        case .OK: true
        case .continue: models.filter(\.isEdited).allSatisfy { $0.save() }
        default: false
        }
    }

    /// What closing these would lose.
    static func loss(fuses: Int, masks: Int, projects: Int) -> String {
        [fuses == 0 ? nil : fuses == 1 ? "A fuse has not finished. It will stop, and nothing of it is saved." : "\(fuses) fuses have not finished. They will stop, and nothing of them is saved.",
         masks == 0 ? nil : masks == 1 ? "The changes to a mask are not saved." : "The changes to \(masks) masks are not saved.",
         projects == 0 ? nil : projects == 1 ? "The changes to a project are not saved." : "The changes to \(projects) projects are not saved."].compactMap { $0 }.joined(separator: " ")
    }
}

/// Asks before a window closes and something would be lost. SwiftUI's own way to do this
/// also asks for each window in turn when the app quits. Everything else goes on to
/// SwiftUI's delegate.
@MainActor final class CloseGuard: NSObject, NSWindowDelegate {
    private weak var model: AppModel?
    nonisolated(unsafe) private weak var original: (any NSWindowDelegate)?
    private var isAsking = false

    init(_ model: AppModel, _ window: NSWindow) {
        self.model = model
        original = window.delegate
        super.init()
        window.delegate = self
    }

    nonisolated override func responds(to selector: Selector!) -> Bool { super.responds(to: selector) || original?.responds(to: selector) == true }
    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { original }

    func windowShouldClose(_ window: NSWindow) -> Bool {
        guard let model, let alert = Stacks.alert("Close this window?", "Close", [model]) else { return original?.windowShouldClose?(window) ?? true }
        guard !isAsking else { return false }
        isAsking = true
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { [weak self] answer in
            self?.isAsking = false
            alert.window.orderOut(nil)  // Saving may ask for a name
            if Stacks.mayEnd(answer, [model]) { window.close() }
        }
        return false
    }
}
