import AppKit
import SwiftUI

/// The one window. Its content is SwiftUI; the canvas inside it is AppKit.
/// Standard edit actions that no text view claims arrive here and become
/// graph commands.
@MainActor
final class MainWindow: NSWindow {
    let app: AppModel
    private let canvas: CanvasController

    init(app: AppModel, canvas: CanvasController) {
        self.app = app
        self.canvas = canvas
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1360, height: 860),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Graphite"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = false
        tabbingMode = .disallowed
        minSize = NSSize(width: 960, height: 600)
        backgroundColor = Theme.NS.chrome
        isReleasedWhenClosed = false
        let host = NSHostingView(rootView: MainView(app: app, canvas: canvas))
        // The title row draws its own titlebar; the content needs no inset for it.
        host.safeAreaRegions = []
        contentView = host
        if app.paths.isIsolated {
            center()
        } else if !setFrameUsingName("MainWindow") {
            center()
        }
        if !app.paths.isIsolated { setFrameAutosaveName("MainWindow") }

        // Text undo belongs to one editing session; once it ends, graph undo takes over.
        NotificationCenter.default.addObserver(self, selector: #selector(textEditingEnded),
                                               name: NSText.didEndEditingNotification, object: nil)
    }

    /// Sizes the top bar so the window's close, minimize and zoom buttons sit
    /// centered in it, wherever this version of macOS puts them.
    func matchTopBarToWindowButtons() {
        guard let button = standardWindowButton(.closeButton), let container = button.superview else { return }
        let center = container.convert(CGPoint(x: button.frame.midX, y: button.frame.midY), to: nil)
        let fromTop = frame.height - center.y
        guard fromTop > 0, fromTop < 40 else { return }
        app.topBarHeight = max(28, (fromTop * 2).rounded())
    }

    @objc private func textEditingEnded(_ note: Notification) {
        guard (note.object as? NSView)?.window === self else { return }
        undoManager?.removeAllActions()
    }

    override func sendEvent(_ event: NSEvent) {
        // Typing straight after creating a card goes into the card, even
        // before its editor is on screen. Shortcuts are never held.
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .control]).isEmpty,
           canvas.holdKey(event) {
            return
        }
        super.sendEvent(event)
    }

    /// A text view is being edited, so text actions belong to it.
    private var textHasFocus: Bool { firstResponder is NSText }

    @objc func undo(_ sender: Any?) {
        if textHasFocus, let um = undoManager, um.canUndo {
            um.undo()
            return
        }
        app.perform(.undo)
    }

    @objc func redo(_ sender: Any?) {
        if textHasFocus, let um = undoManager, um.canRedo {
            um.redo()
            return
        }
        app.perform(.redo)
    }

    @objc func cut(_ sender: Any?) { app.perform(.cut) }
    @objc func copy(_ sender: Any?) { app.perform(.copy) }
    @objc func paste(_ sender: Any?) { app.perform(.paste) }
    @objc func delete(_ sender: Any?) { app.perform(.delete) }
    @objc override func selectAll(_ sender: Any?) { app.perform(.selectAll) }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)):
            if textHasFocus, let um = undoManager, um.canUndo {
                item.title = um.undoMenuItemTitle
                return true
            }
            item.title = app.menuTitle(.undo)
            return app.isEnabled(.undo)
        case #selector(redo(_:)):
            if textHasFocus, let um = undoManager, um.canRedo {
                item.title = um.redoMenuItemTitle
                return true
            }
            item.title = app.menuTitle(.redo)
            return app.isEnabled(.redo)
        case #selector(cut(_:)): return app.isEnabled(.cut)
        case #selector(copy(_:)): return app.isEnabled(.copy)
        case #selector(paste(_:)): return app.isEnabled(.paste) && NSPasteboard.general.string(forType: .string) != nil
        case #selector(delete(_:)): return app.isEnabled(.delete)
        case #selector(selectAll(_:)): return app.isEnabled(.selectAll)
        default: return super.validateMenuItem(item)
        }
    }
}
