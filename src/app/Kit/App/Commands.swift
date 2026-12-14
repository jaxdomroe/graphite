import AppKit

/// A keyboard shortcut. Shortcuts with ⌘ or ⌃ are menu key equivalents;
/// the rest are handled by the canvas while it has focus.
public struct Shortcut: Equatable, Sendable {
    public enum Key: Equatable, Sendable {
        case char(String)
        case returnKey, tab, delete, escape, space, left, right, up, down
    }

    public let key: Key
    public let modifiers: NSEvent.ModifierFlags

    public init(_ key: Key, _ modifiers: NSEvent.ModifierFlags = []) {
        self.key = key
        self.modifiers = modifiers
    }

    public static func cmd(_ c: String) -> Shortcut { Shortcut(.char(c), .command) }
    public static func shiftCmd(_ c: String) -> Shortcut { Shortcut(.char(c), [.command, .shift]) }
    public static func altCmd(_ c: String) -> Shortcut { Shortcut(.char(c), [.command, .option]) }

    /// True when the menu bar can own this shortcut.
    public var isMenuShortcut: Bool { modifiers.contains(.command) || modifiers.contains(.control) }

    public var menuKeyEquivalent: String {
        switch key {
        // Shifted punctuation matches the character the keyboard produces.
        case .char(let c) where modifiers.contains(.shift) && c == "]": "}"
        case .char(let c) where modifiers.contains(.shift) && c == "[": "{"
        // A shifted letter is matched as the capital the keyboard types.
        case .char(let c) where modifiers.contains(.shift): c.uppercased()
        case .char(let c): c
        case .returnKey: "\r"
        case .tab: "\t"
        case .delete: "\u{8}"
        case .escape: "\u{1b}"
        case .space: " "
        case .left: String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case .right: String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case .up: String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case .down: String(UnicodeScalar(NSDownArrowFunctionKey)!)
        }
    }

    /// macOS notation, for example ⇧⌘B.
    public var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        switch key {
        case .char(let c): s += c.uppercased()
        case .returnKey: s += "↩"
        case .tab: s += "⇥"
        case .delete: s += "⌫"
        case .escape: s += "⎋"
        case .space: s += "Space"
        case .left: s += "←"
        case .right: s += "→"
        case .up: s += "↑"
        case .down: s += "↓"
        }
        return s
    }
}

public enum CommandGroup: String, CaseIterable, Sendable {
    case file = "File", edit = "Edit", card = "Card", arrange = "Arrange", view = "View", agent = "Agent", app = "Graphite"
}

/// Every action a person can invoke. Menus, the toolbars, the command palette
/// and the shortcuts reference are generated from this list.
public enum Command: String, CaseIterable, Identifiable, Sendable {
    case home, newGraph, open, openFolder, save, saveAs, close, revealFolder, exportPlan
    case undo, redo, cut, copy, paste, duplicate, delete, selectAll, deselect, find
    case newCard, newConnectedCard, editCard, linkSelected, unlinkSelected, reverseLink, autoCategory, resetColor
    case statusTodo, statusActive, statusDone, statusBlocked
    case tidyUp, tidySelection, compact, insertColumn, insertRow, moveLeft, moveRight, moveUp, moveDown
    case zoomIn, zoomOut, zoomToFit, actualSize, zoomToSelection
    case toggleOutline, toggleProperties, toggleAgent, toggleHeader, toggleLinkLabels
    case commandPalette, nextGraph, previousGraph
    case build, buildSelection, planWithAI, mapFolder, askAgent, stopAgent, chooseFolder, newSession, resetProgress
    case replaceWithPlan, addPlanBeside, discardPlan
    case settings, shortcuts, about

    public var id: String { rawValue }

    public struct Info: Sendable {
        public let title: String
        public let group: CommandGroup
        public let shortcut: Shortcut?
        public let symbol: String
        public let keywords: String
    }

    public var info: Info {
        switch self {
        case .home: Info(title: "Home", group: .file, shortcut: .shiftCmd("h"), symbol: "house", keywords: "projects start recent library")
        case .newGraph: Info(title: "New Graph", group: .file, shortcut: .cmd("n"), symbol: "doc.badge.plus", keywords: "create document blank")
        case .open: Info(title: "Open…", group: .file, shortcut: .cmd("o"), symbol: "folder", keywords: "load file")
        case .openFolder: Info(title: "Open Folder…", group: .file, shortcut: .shiftCmd("o"), symbol: "folder.badge.gearshape", keywords: "project repository workspace directory")
        case .save: Info(title: "Save", group: .file, shortcut: .cmd("s"), symbol: "square.and.arrow.down", keywords: "write")
        case .saveAs: Info(title: "Save As…", group: .file, shortcut: .shiftCmd("s"), symbol: "square.and.arrow.down.on.square", keywords: "copy duplicate file")
        case .close: Info(title: "Close Graph", group: .file, shortcut: .cmd("w"), symbol: "xmark", keywords: "tab")
        case .revealFolder: Info(title: "Show Folder in Finder", group: .file, shortcut: nil, symbol: "arrow.up.forward.square", keywords: "reveal workspace")
        case .exportPlan: Info(title: "Export Plan as Markdown…", group: .file, shortcut: nil, symbol: "square.and.arrow.up", keywords: "share document markdown")

        case .undo: Info(title: "Undo", group: .edit, shortcut: .cmd("z"), symbol: "arrow.uturn.backward", keywords: "")
        case .redo: Info(title: "Redo", group: .edit, shortcut: .shiftCmd("z"), symbol: "arrow.uturn.forward", keywords: "")
        case .cut: Info(title: "Cut", group: .edit, shortcut: .cmd("x"), symbol: "scissors", keywords: "")
        case .copy: Info(title: "Copy", group: .edit, shortcut: .cmd("c"), symbol: "doc.on.doc", keywords: "")
        case .paste: Info(title: "Paste", group: .edit, shortcut: .cmd("v"), symbol: "doc.on.clipboard", keywords: "")
        case .duplicate: Info(title: "Duplicate", group: .edit, shortcut: .cmd("d"), symbol: "plus.square.on.square", keywords: "clone copy")
        case .delete: Info(title: "Delete", group: .edit, shortcut: Shortcut(.delete), symbol: "trash", keywords: "remove")
        case .selectAll: Info(title: "Select All", group: .edit, shortcut: .cmd("a"), symbol: "checklist", keywords: "")
        case .deselect: Info(title: "Deselect", group: .edit, shortcut: Shortcut(.escape), symbol: "square.dashed", keywords: "clear selection none")
        case .find: Info(title: "Find Card…", group: .edit, shortcut: .cmd("f"), symbol: "magnifyingglass", keywords: "search jump go to")

        case .newCard: Info(title: "New Card", group: .card, shortcut: .altCmd("n"), symbol: "rectangle.badge.plus", keywords: "add create node")
        case .newConnectedCard: Info(title: "New Connected Card", group: .card, shortcut: Shortcut(.tab), symbol: "arrow.right.square", keywords: "child add next step")
        case .editCard: Info(title: "Edit Card", group: .card, shortcut: Shortcut(.returnKey), symbol: "pencil", keywords: "rename notes title write")
        case .linkSelected: Info(title: "Link Selected Cards", group: .card, shortcut: .cmd("l"), symbol: "link", keywords: "connect chain")
        case .unlinkSelected: Info(title: "Unlink Selected Cards", group: .card, shortcut: .shiftCmd("l"), symbol: "link.badge.plus", keywords: "disconnect remove")
        case .reverseLink: Info(title: "Reverse Link", group: .card, shortcut: nil, symbol: "arrow.left.arrow.right", keywords: "flip direction")
        case .autoCategory: Info(title: "Automatic Category", group: .card, shortcut: nil, symbol: "wand.and.stars", keywords: "classify color")
        case .resetColor: Info(title: "Use Category Color", group: .card, shortcut: nil, symbol: "paintbrush", keywords: "reset color")
        case .statusTodo: Info(title: "Mark as To Do", group: .card, shortcut: nil, symbol: CardStatus.todo.symbol, keywords: "status pending reset")
        case .statusActive: Info(title: "Mark as In Progress", group: .card, shortcut: nil, symbol: CardStatus.active.symbol, keywords: "status working")
        case .statusDone: Info(title: "Mark as Done", group: .card, shortcut: nil, symbol: CardStatus.done.symbol, keywords: "status complete finished")
        case .statusBlocked: Info(title: "Mark as Blocked", group: .card, shortcut: nil, symbol: CardStatus.blocked.symbol, keywords: "status failed")

        case .tidyUp: Info(title: "Tidy Up", group: .arrange, shortcut: .altCmd("l"), symbol: "square.grid.3x3.square", keywords: "auto layout arrange organize")
        case .tidySelection: Info(title: "Tidy Selection", group: .arrange, shortcut: nil, symbol: "square.grid.2x2", keywords: "arrange layout")
        case .compact: Info(title: "Remove Empty Rows and Columns", group: .arrange, shortcut: nil, symbol: "arrow.down.right.and.arrow.up.left", keywords: "compact tighten gaps")
        case .insertColumn: Info(title: "Insert Column", group: .arrange, shortcut: nil, symbol: "rectangle.split.3x1", keywords: "space shift right")
        case .insertRow: Info(title: "Insert Row", group: .arrange, shortcut: nil, symbol: "rectangle.split.1x2", keywords: "space shift down")
        case .moveLeft: Info(title: "Move Left", group: .arrange, shortcut: Shortcut(.left, .option), symbol: "arrow.left", keywords: "nudge cell")
        case .moveRight: Info(title: "Move Right", group: .arrange, shortcut: Shortcut(.right, .option), symbol: "arrow.right", keywords: "nudge cell")
        case .moveUp: Info(title: "Move Up", group: .arrange, shortcut: Shortcut(.up, .option), symbol: "arrow.up", keywords: "nudge cell")
        case .moveDown: Info(title: "Move Down", group: .arrange, shortcut: Shortcut(.down, .option), symbol: "arrow.down", keywords: "nudge cell")

        case .zoomIn: Info(title: "Zoom In", group: .view, shortcut: .cmd("="), symbol: "plus.magnifyingglass", keywords: "magnify")
        case .zoomOut: Info(title: "Zoom Out", group: .view, shortcut: .cmd("-"), symbol: "minus.magnifyingglass", keywords: "")
        case .zoomToFit: Info(title: "Fit Graph", group: .view, shortcut: .cmd("0"), symbol: "arrow.up.left.and.down.right.magnifyingglass", keywords: "zoom all overview")
        case .actualSize: Info(title: "Actual Size", group: .view, shortcut: .cmd("1"), symbol: "1.magnifyingglass", keywords: "100% zoom")
        case .zoomToSelection: Info(title: "Zoom to Selection", group: .view, shortcut: .altCmd("0"), symbol: "viewfinder", keywords: "focus")
        case .toggleOutline: Info(title: "Outline", group: .view, shortcut: .altCmd("1"), symbol: "sidebar.left", keywords: "panel list")
        case .toggleProperties: Info(title: "Properties", group: .view, shortcut: .altCmd("2"), symbol: "slider.horizontal.3", keywords: "panel inspector")
        case .toggleAgent: Info(title: "Agent", group: .view, shortcut: .altCmd("3"), symbol: "bubble.left.and.text.bubble.right", keywords: "panel chat transcript")
        case .toggleHeader: Info(title: "Canvas Toolbar", group: .view, shortcut: .altCmd("4"), symbol: "rectangle.topthird.inset.filled", keywords: "header tools hide show")
        case .toggleLinkLabels: Info(title: "Link Labels", group: .view, shortcut: nil, symbol: "textformat", keywords: "edge text")
        case .commandPalette: Info(title: "Command Palette…", group: .view, shortcut: .cmd("k"), symbol: "command", keywords: "actions search run")
        case .nextGraph: Info(title: "Show Next Graph", group: .view, shortcut: .shiftCmd("]"), symbol: "chevron.right", keywords: "tab")
        case .previousGraph: Info(title: "Show Previous Graph", group: .view, shortcut: .shiftCmd("["), symbol: "chevron.left", keywords: "tab")

        case .build: Info(title: "Build Graph", group: .agent, shortcut: .cmd("b"), symbol: "hammer", keywords: "run execute ai agent")
        case .buildSelection: Info(title: "Build Selected Cards", group: .agent, shortcut: .shiftCmd("b"), symbol: "hammer.circle", keywords: "run execute ai agent")
        case .planWithAI: Info(title: "Plan with AI…", group: .agent, shortcut: .shiftCmd("p"), symbol: "list.bullet.rectangle", keywords: "generate graph idea ai agent design")
        case .mapFolder: Info(title: "Map Folder", group: .agent, shortcut: nil, symbol: "map", keywords: "analyze codebase generate graph repository architecture")
        case .askAgent: Info(title: "Ask Agent…", group: .agent, shortcut: .cmd("j"), symbol: "text.bubble", keywords: "chat prompt message")
        case .stopAgent: Info(title: "Stop Agent", group: .agent, shortcut: .cmd("."), symbol: "stop.circle", keywords: "cancel interrupt halt")
        case .chooseFolder: Info(title: "Choose Working Folder…", group: .agent, shortcut: nil, symbol: "folder.badge.plus", keywords: "attach directory project")
        case .newSession: Info(title: "New Agent Session", group: .agent, shortcut: nil, symbol: "arrow.clockwise", keywords: "reset conversation clear context")
        case .resetProgress: Info(title: "Reset Build Progress", group: .agent, shortcut: nil, symbol: "arrow.counterclockwise", keywords: "status clear todo")
        case .replaceWithPlan: Info(title: "Replace Graph with Plan", group: .agent, shortcut: nil, symbol: "arrow.triangle.2.circlepath", keywords: "accept apply proposal review")
        case .addPlanBeside: Info(title: "Add Plan Beside Graph", group: .agent, shortcut: nil, symbol: "rectangle.split.2x1", keywords: "accept apply merge append proposal review")
        case .discardPlan: Info(title: "Discard Plan", group: .agent, shortcut: nil, symbol: "xmark.circle", keywords: "decline reject proposal review")

        case .settings: Info(title: "Settings…", group: .app, shortcut: .cmd(","), symbol: "gearshape", keywords: "preferences options node appearance")
        case .shortcuts: Info(title: "Keyboard Shortcuts", group: .app, shortcut: .cmd("/"), symbol: "keyboard", keywords: "keys help reference")
        case .about: Info(title: "About Graphite", group: .app, shortcut: nil, symbol: "info.circle", keywords: "version")
        }
    }

    public var title: String { info.title }
    public var symbol: String { info.symbol }

    /// Name and shortcut, for the tooltips of icon-only controls.
    public var tooltip: String {
        guard let s = info.shortcut else { return title.replacingOccurrences(of: "…", with: "") }
        return "\(title.replacingOccurrences(of: "…", with: "")) (\(s.display))"
    }

    public var status: CardStatus? {
        switch self {
        case .statusTodo: .todo
        case .statusActive: .active
        case .statusDone: .done
        case .statusBlocked: .blocked
        default: nil
        }
    }
}
