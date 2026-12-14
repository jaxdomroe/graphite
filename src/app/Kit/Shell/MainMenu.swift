import AppKit

extension AppDelegate {
    /// The menu bar. Every command appears in it, so each has a home people
    /// can find and a key equivalent they can learn.
    func buildMainMenu() -> NSMenu {
        let main = NSMenu()
        add(appMenu(), to: main)
        for title in ["File", "Edit", "Card", "Arrange", "View", "Agent"] {
            if let menu = commandMenu(title) { add(menu, to: main) }
        }
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        add(window, to: main)
        NSApp.windowsMenu = window
        if let help = commandMenu("Help") {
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

    /// One of the command menus of the menu bar.
    private func commandMenu(_ title: String) -> NSMenu? {
        let menu = NSMenu(title: title)
        func add(_ commands: [Command?]) {
            for c in commands { menu.addItem(c.map(item) ?? .separator()) }
        }
        switch title {
        case "File":
            add([.newGraph, .open, .openFolder])
            menu.addItem(recentItem())
            add([nil, .home, nil, .close, .save, .saveAs, nil, .revealFolder, .exportPlan])
        case "Edit":
            add([.undo, .redo, nil, .cut, .copy, .paste, .duplicate, .delete, nil, .selectAll, .deselect, nil, .find])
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
            let fullScreen = menu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)),
                                          keyEquivalent: "f")
            fullScreen.keyEquivalentModifierMask = [.command, .control]
        case "Agent":
            add([.askAgent, .planWithAI, nil, .build, .buildSelection, .mapFolder, .stopAgent, nil,
                 .replaceWithPlan, .addPlanBeside, .discardPlan, nil,
                 .chooseFolder, .newSession, .resetProgress])
        case "Help":
            add([.shortcuts])
        default:
            return nil
        }
        return menu
    }

    /// "Open Recent", filled by the system.
    private func recentItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Open Recent")
        menu.addItem(withTitle: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments(_:)),
                     keyEquivalent: "")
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
