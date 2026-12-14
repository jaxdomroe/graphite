import AppKit

extension AppDelegate {
    /// The titles of the menus the top bar shows inside the window.
    static let windowMenuTitles = ["File", "Edit", "Card", "Arrange", "View", "Agent", "Help"]

    /// The menu bar. Every command appears in it, so each has a home people
    /// can find and a key equivalent they can learn.
    func buildMainMenu() -> NSMenu {
        let main = NSMenu()
        add(appMenu(), to: main)
        for title in ["File", "Edit", "Card", "Arrange", "View", "Agent"] {
            if let menu = commandMenu(title, inWindow: false) { add(menu, to: main) }
        }
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        add(window, to: main)
        NSApp.windowsMenu = window
        if let help = commandMenu("Help", inWindow: false) {
            add(help, to: main)
            NSApp.helpMenu = help
        }
        return main
    }

    private func appMenu() -> NSMenu {
        let menu = NSMenu(title: "Graphite")
        menu.addItem(item(.about))
        menu.addItem(.separator())
        menu.addItem(item(.settings))
        menu.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        menu.addItem(services)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide Graphite", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = menu.addItem(withTitle: "Hide Others",
                                      action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Graphite", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    /// One of the command menus. The copy shown inside the window also carries
    /// what the system menu bar keeps under the app's own menu.
    func commandMenu(_ title: String, inWindow: Bool) -> NSMenu? {
        let menu = NSMenu(title: title)
        func add(_ commands: [Command?]) {
            for c in commands { menu.addItem(c.map(item) ?? .separator()) }
        }
        switch title {
        case "File":
            add([.newGraph, .open, .openFolder])
            menu.addItem(recentItem(inWindow: inWindow))
            add([nil, .home, nil, .close, .save, .saveAs, nil, .revealFolder, .exportPlan])
            if inWindow {
                menu.addItem(.separator())
                menu.addItem(withTitle: "Quit Graphite", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            }
        case "Edit":
            add([.undo, .redo, nil, .cut, .copy, .paste, .duplicate, .delete, nil, .selectAll, .deselect, nil, .find])
            if inWindow { add([nil, .settings]) }
        case "Card":
            add([.newCard, .newConnectedCard, .editCard, nil, .linkSelected, .unlinkSelected, .reverseLink, nil,
                 .statusTodo, .statusActive, .statusDone, .statusBlocked, nil, .autoCategory, .resetColor])
        case "Arrange":
            add([.tidyUp, .tidySelection, .compact, nil, .insertColumn, .insertRow, nil,
                 .moveLeft, .moveRight, .moveUp, .moveDown])
        case "View":
            add([.toggleOutline, .toggleProperties, .toggleAgent, .toggleHeader, .toggleLinkLabels, nil,
                 .zoomIn, .zoomOut, .zoomToFit, .actualSize, .zoomToSelection, nil,
                 .commandPalette, .nextGraph, .previousGraph, nil])
            if inWindow {
                let appearance = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
                appearance.submenu = appearanceMenu()
                menu.addItem(appearance)
            }
            let fullScreen = menu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)),
                                          keyEquivalent: "f")
            fullScreen.keyEquivalentModifierMask = [.command, .control]
        case "Agent":
            add([.askAgent, .planWithAI, nil, .build, .buildSelection, .mapFolder, .stopAgent, nil,
                 .replaceWithPlan, .addPlanBeside, .discardPlan, nil,
                 .chooseFolder, .newSession, .resetProgress])
        case "Help":
            add([.shortcuts])
            if inWindow { add([nil, .about]) }
        default:
            return nil
        }
        return menu
    }

    private func appearanceMenu() -> NSMenu {
        let menu = NSMenu(title: "Appearance")
        for choice in AppearanceChoice.allCases {
            menu.addItem(ActionItem(choice.title, state: app.settings.appearance == choice) { [weak self] in
                self?.app.settings.appearance = choice
            })
        }
        return menu
    }

    /// "Open Recent". The system fills the menu bar's copy; the window's copy
    /// is built from the same list.
    private func recentItem(inWindow: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Open Recent")
        if inWindow {
            let urls = app.paths.isIsolated ? [] : NSDocumentController.shared.recentDocumentURLs
            for url in urls {
                let entry = ActionItem(url.lastPathComponent) { [weak self] in self?.app.open(url) }
                entry.image = NSWorkspace.shared.icon(forFile: url.path)
                entry.image?.size = NSSize(width: 16, height: 16)
                menu.addItem(entry)
            }
            if !urls.isEmpty { menu.addItem(.separator()) }
            menu.addItem(ActionItem("Clear Menu", enabled: !urls.isEmpty) {
                NSDocumentController.shared.clearRecentDocuments(nil)
            })
        } else {
            menu.addItem(withTitle: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments(_:)),
                         keyEquivalent: "")
        }
        item.submenu = menu
        return item
    }

    private func add(_ menu: NSMenu, to main: NSMenu) {
        let top = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        top.submenu = menu
        main.addItem(top)
    }

    private func item(_ command: Command) -> NSMenuItem {
        // Text views handle these themselves when they have focus.
        let standard: Selector? = switch command {
        case .undo: #selector(MainWindow.undo(_:))
        case .redo: #selector(MainWindow.redo(_:))
        case .cut: #selector(NSText.cut(_:))
        case .copy: #selector(NSText.copy(_:))
        case .paste: #selector(NSText.paste(_:))
        case .delete: #selector(NSText.delete(_:))
        case .selectAll: #selector(NSText.selectAll(_:))
        default: nil
        }
        let item = NSMenuItem(title: command.title, action: standard ?? #selector(performCommand(_:)), keyEquivalent: "")
        if standard == nil { item.target = self }
        item.representedObject = command.rawValue
        if let shortcut = command.info.shortcut, shortcut.isMenuShortcut {
            item.keyEquivalent = shortcut.menuKeyEquivalent
            item.keyEquivalentModifierMask = shortcut.modifiers
        }
        return item
    }
}
