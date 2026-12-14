import AppKit
import SwiftUI

/// Starts the app, builds the menu bar and routes menu commands.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    public let app = AppModel()
    private var window: MainWindow?
    private var canvas: CanvasController?
    private var settingsWindow: NSWindow?
    private var shortcutsWindow: NSWindow?
    private var pendingURLs: [URL] = []
    private var launched = false
    private var script: DevScript?

    override public init() { super.init() }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = buildMainMenu()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let canvas = CanvasController(app: app)
        self.canvas = canvas
        app.canvas = canvas
        let window = MainWindow(app: app, canvas: canvas)
        window.delegate = self
        self.window = window
        app.windowProvider = { [weak self] in self?.window }
        app.presentSettings = { [weak self] in self?.showSettings() }
        app.presentShortcuts = { [weak self] in self?.showShortcuts() }
        app.menuProvider = { [weak self] title in self?.commandMenu(title, inWindow: true) }
        app.settings.onAppearanceChange = { [weak self] in self?.applyAppearance() }
        applyAppearance()

        app.start()
        launched = true
        for url in pendingURLs { app.open(url) }
        pendingURLs = []

        window.makeKeyAndOrderFront(nil)
        window.matchTopBarToWindowButtons()
        NSApp.activate()
        script = DevScript.fromEnvironment(app: app, window: window, canvas: canvas)
        script?.start()
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        if launched {
            for url in urls { app.open(url) }
        } else {
            pendingURLs += urls
        }
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if app.documents.contains(where: { $0.agent.busy }) && script == nil {
            let alert = NSAlert()
            alert.messageText = "The agent is still working"
            alert.informativeText = "Quitting stops it. Progress so far is kept."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() != .alertFirstButtonReturn { return .terminateCancel }
        }
        app.prepareToQuit()
        for doc in app.documents where doc.agent.busy { doc.stopAgent() }
        return .terminateNow
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: - Window

    public func windowDidEnterFullScreen(_ notification: Notification) { app.fullScreen = true }
    public func windowDidExitFullScreen(_ notification: Notification) { app.fullScreen = false }

    private func applyAppearance() {
        let appearance = app.settings.appearance.nsAppearance
        if NSApp.appearance != appearance { NSApp.appearance = appearance }
    }

    private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(app: app)))
            window.title = "Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func showShortcuts() {
        if shortcutsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: ShortcutsView()))
            window.title = "Keyboard Shortcuts"
            window.styleMask = [.titled, .closable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 560, height: 620))
            window.center()
            shortcutsWindow = window
        }
        shortcutsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Menu commands

    @objc func performCommand(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let command = Command(rawValue: raw) else { return }
        app.perform(command)
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(performCommand(_:)), let raw = item.representedObject as? String,
              let command = Command(rawValue: raw) else { return true }
        item.title = app.menuTitle(command)
        item.state = app.isChecked(command) ? .on : .off
        return app.isEnabled(command)
    }
}
