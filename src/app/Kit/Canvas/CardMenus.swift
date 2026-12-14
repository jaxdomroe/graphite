import AppKit

/// Menus for a card's status, category and color, shared by the canvas's
/// context menu, the canvas toolbar and the properties panel.
@MainActor
enum CardMenus {
    static func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    static func status(_ doc: DocumentModel, _ cards: [Card]) -> NSMenu {
        let menu = NSMenu()
        let ids = cards.map(\.id)
        for status in CardStatus.allCases {
            let on = !cards.isEmpty && cards.allSatisfy { $0.status == status }
            menu.addItem(ActionItem(status.title, state: on) { [weak doc] in doc?.setStatus(ids, status) })
        }
        return menu
    }

    static func category(_ doc: DocumentModel, _ cards: [Card]) -> NSMenu {
        let menu = NSMenu()
        let ids = cards.map(\.id)
        let automatic = cards.allSatisfy { !$0.categoryLocked }
        menu.addItem(ActionItem("Automatic", state: automatic) { [weak doc] in doc?.setCategory(ids, nil) })
        menu.addItem(.separator())
        for category in Category.all {
            let on = !automatic && cards.allSatisfy { $0.category == category.index }
            let item = ActionItem(category.title, state: on) { [weak doc] in doc?.setCategory(ids, category) }
            item.image = swatch(Theme.nsColor(rgb: category.rgb))
            item.toolTip = category.summary
            menu.addItem(item)
        }
        return menu
    }

    static func color(_ doc: DocumentModel, _ cards: [Card]) -> NSMenu {
        let menu = NSMenu()
        let ids = cards.map(\.id)
        let none = cards.allSatisfy { $0.customColor == nil }
        menu.addItem(ActionItem("Category Color", state: none) { [weak doc] in doc?.setColor(ids, nil) })
        menu.addItem(.separator())
        for (i, rgb) in Theme.swatches.enumerated() {
            let on = cards.allSatisfy { $0.customColor == rgb }
            let item = ActionItem(Theme.swatchNames[i], state: on) { [weak doc] in doc?.setColor(ids, rgb) }
            item.image = swatch(Theme.nsColor(rgb: rgb))
            menu.addItem(item)
        }
        return menu
    }

    static func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 2.5, yRadius: 2.5).fill()
            return true
        }
    }
}
