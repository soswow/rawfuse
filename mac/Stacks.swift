import AppKit
import Observation

/// The open windows. Each holds one stack, and windows can be tabs of each other.
@MainActor @Observable final class Stacks {
    static let shared = Stacks()

    private(set) var models: [AppModel] = []
    /// Asks SwiftUI for a new window, which then calls `add`.
    @ObservationIgnored var newWindow: (() -> Void)?
    /// What the next windows will show, and the window they become tabs of.
    @ObservationIgnored private var pending: [(urls: [URL], host: AppModel?)] = []
    @ObservationIgnored private var isOpening = false  // A new window was asked for
    @ObservationIgnored private var hosts: [ObjectIdentifier: AppModel] = [:]

    /// The model of a new window.
    func add() -> AppModel {
        isOpening = false
        let model = AppModel()
        models.append(model)
        if !pending.isEmpty {
            let next = pending.removeFirst()
            if let host = next.host { hosts[ObjectIdentifier(model)] = host }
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

    /// Opens a window for each list of files, as tabs of `host` if one is given.
    func open(_ stacks: [[URL]], besides host: AppModel? = nil) {
        pending += stacks.map { ($0, host) }
        openNext()
    }

    /// Files opened from the Finder or dropped on the Dock icon.
    func receive(_ urls: [URL]) {
        var stacks = FuseSetup.stacks(in: urls)
        if let front = (models.first { $0.window?.isKeyWindow == true } ?? models.last), front.isEmpty, !stacks.isEmpty { front.receive(stacks.removeFirst()) }
        open(stacks)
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
        guard let host = hosts.removeValue(forKey: ObjectIdentifier(model))?.window else { return }
        DispatchQueue.main.async {  // Not while SwiftUI is still setting the window up
            (host.tabGroup?.windows.last ?? host).addTabbedWindow(window, ordered: .above)
            // A new empty tab is there to be used; tabs of split brackets follow the one in front.
            (model.isEmpty ? window : host).makeKeyAndOrderFront(nil)
        }
    }

    var waitingToFuse: [AppModel] { models.filter(\.needsFuse) }
    func fuseAll() { for model in waitingToFuse { model.startFuse() } }

    var mayQuit: Bool {
        let fuses = models.count(where: \.isFusing), masks = models.count(where: \.hasUnsavedMask)
        return fuses + masks == 0 || Self.alert("Quit Rawfuse?", "Quit", fuses: fuses, masks: masks).runModal() == .alertFirstButtonReturn
    }

    static func alert(_ question: String, _ action: String, fuses: Int, masks: Int) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = loss(fuses: fuses, masks: masks)
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        return alert
    }

    /// What closing these would lose.
    static func loss(fuses: Int, masks: Int) -> String {
        [fuses == 0 ? nil : fuses == 1 ? "A fuse has not finished. It will stop, and nothing of it is saved." : "\(fuses) fuses have not finished. They will stop, and nothing of them is saved.",
         masks == 0 ? nil : masks == 1 ? "The changes to a mask are not saved." : "The changes to \(masks) masks are not saved."].compactMap { $0 }.joined(separator: " ")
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
        guard let model, model.isFusing || model.hasUnsavedMask else { return original?.windowShouldClose?(window) ?? true }
        guard !isAsking else { return false }
        isAsking = true
        window.makeKeyAndOrderFront(nil)
        Stacks.alert("Close this window?", "Close", fuses: model.isFusing ? 1 : 0, masks: model.hasUnsavedMask ? 1 : 0).beginSheetModal(for: window) { [weak self] answer in
            self?.isAsking = false
            if answer == .alertFirstButtonReturn { window.close() }
        }
        return false
    }
}
