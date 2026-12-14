import AppKit
import Foundation

/// Plays back a script of real mouse and keyboard events, for testing the app
/// end to end. Enabled by GRAPHITE_SCRIPT; see docs/DEVELOPMENT.md.
@MainActor
final class DevScript {
    private struct Step {
        let verb: String
        let args: [String]
        let rest: String
        let line: Int
    }

    private let app: AppModel
    private weak var window: NSWindow?
    private let canvas: CanvasController
    private var steps: [Step] = []
    private var next = 0
    private var waitTicks = 20 // lets the first layout settle
    private var failures = 0
    private var timer: Timer?
    private let started = Date()

    static func fromEnvironment(app: AppModel, window: NSWindow, canvas: CanvasController) -> DevScript? {
        guard let path = ProcessInfo.processInfo.environment["GRAPHITE_SCRIPT"], !path.isEmpty else { return nil }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            FileHandle.standardError.write(Data("script: cannot read \(path)\n".utf8))
            return nil
        }
        let script = DevScript(app: app, window: window, canvas: canvas)
        script.parse(text)
        return script
    }

    private init(app: AppModel, window: NSWindow, canvas: CanvasController) {
        self.app = app
        self.window = window
        self.canvas = canvas
    }

    private func parse(_ text: String) {
        for (i, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            let verb = words[0]
            let rest = line.count > verb.count ? String(line.dropFirst(verb.count + 1)) : ""
            let args = Array(words.dropFirst())
            // Pointer gestures become one event per tick, as real input arrives.
            switch verb {
            case "click", "dblclick", "rclick", "click-card", "dblclick-card", "click-cell", "dblclick-cell":
                steps.append(Step(verb: verb, args: args, rest: rest, line: i + 1))
                steps.append(Step(verb: "wait", args: ["2"], rest: "", line: i + 1))
            case "drag", "drag-card", "drag-cells":
                // Resolved when it runs, since card positions are only known then.
                steps.append(Step(verb: "_" + verb, args: args, rest: rest, line: i + 1))
                steps.append(Step(verb: "wait", args: ["2"], rest: "", line: i + 1))
            default:
                steps.append(Step(verb: verb, args: args, rest: rest, line: i + 1))
            }
        }
    }

    func start() {
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        if Date().timeIntervalSince(started) > 120 {
            print("fail script did not finish within two minutes")
            exit(2)
        }
        if waitTicks > 0 {
            waitTicks -= 1
            return
        }
        guard next < steps.count else {
            finish()
            return
        }
        let step = steps[next]
        next += 1
        run(step)
    }

    private func finish() {
        timer?.invalidate()
        app.prepareToQuit()
        print(failures == 0 ? "script passed" : "script failed: \(failures) expectation(s)")
        exit(failures == 0 ? 0 : 1)
    }

    private func fail(_ step: Step, _ message: String) {
        failures += 1
        print("fail line \(step.line): \(message)")
    }

    // MARK: - Steps

    private func run(_ s: Step) {
        let a = s.args
        switch s.verb {
        case "wait":
            waitTicks = Int(a.first ?? "1") ?? 1
        case "click", "dblclick", "rclick":
            guard let p = point(a) else { return fail(s, "expected X Y") }
            click(at: p, count: s.verb == "dblclick" ? 2 : 1, right: s.verb == "rclick")
        case "click-card", "dblclick-card":
            guard let p = cardCenter(a.first ?? "0", s) else { return }
            click(at: p, count: s.verb == "dblclick-card" ? 2 : 1, right: false)
        case "click-cell", "dblclick-cell":
            guard a.count >= 2, let col = Int(a[0]), let row = Int(a[1]) else { return fail(s, "expected C R") }
            click(at: cellCenter(Cell(col, row)), count: s.verb == "dblclick-cell" ? 2 : 1, right: false)
        case "_drag":
            guard a.count >= 4, let from = point(a), let to = point(Array(a[2...])) else { return fail(s, "expected X1 Y1 X2 Y2") }
            queueDrag(from: from, to: to, flags: a.contains("shift") ? .shift : [], line: s.line)
        case "_drag-card":
            // drag-card I C R [shift]: drags card I to the center of cell (C, R).
            guard a.count >= 3, let card = card(a[0], s), let col = Int(a[1]), let row = Int(a[2]) else {
                return fail(s, "expected I C R")
            }
            queueDrag(from: cellCenter(card.cell), to: cellCenter(Cell(col, row)),
                      flags: a.contains("shift") ? .shift : [], line: s.line)
        case "_drag-cells":
            // drag-cells C1 R1 C2 R2: drags between two cell centers, e.g. to draw a selection box.
            let n = a.prefix(4).compactMap { Int($0) }
            guard n.count == 4 else { return fail(s, "expected C1 R1 C2 R2") }
            queueDrag(from: cellCenter(Cell(n[0], n[1])), to: cellCenter(Cell(n[2], n[3])),
                      flags: a.contains("shift") ? .shift : [], line: s.line)
        case "_mouse":
            guard let p = point(a), let raw = UInt(a[2]), let flags = UInt(a[3]) else { return }
            mouse(NSEvent.EventType(rawValue: raw)!, at: p, clicks: 1, flags: NSEvent.ModifierFlags(rawValue: flags))
        case "type":
            for ch in s.rest { key(code: Self.keyCode(for: ch), characters: String(ch), flags: []) }
        case "key":
            guard let name = a.first else { return fail(s, "expected a key name") }
            var flags: NSEvent.ModifierFlags = []
            for m in a.dropFirst() {
                switch m {
                case "cmd": flags.insert(.command)
                case "shift": flags.insert(.shift)
                case "alt", "option": flags.insert(.option)
                case "ctrl": flags.insert(.control)
                default: break
                }
            }
            guard let (code, chars) = Self.namedKey(name) else { return fail(s, "unknown key \(name)") }
            // Shift changes the character a letter key types, as on a real keyboard.
            key(code: code, characters: flags.contains(.shift) ? chars.uppercased() : chars, flags: flags)
        case "command":
            let title = s.rest.lowercased()
            guard let command = Command.allCases.first(where: {
                $0.title.replacingOccurrences(of: "…", with: "").lowercased() == title
            }) else { return fail(s, "no command \(s.rest)") }
            app.perform(command)
        case "appearance":
            app.settings.appearance = AppearanceChoice(rawValue: a.first ?? "system") ?? .system
        case "resize":
            if let w = Double(a.first ?? ""), let h = Double(a.dropFirst().first ?? "") {
                window?.setContentSize(NSSize(width: w, height: h))
                window?.center()
            }
        case "open":
            app.open(URL(fileURLWithPath: s.rest))
        case "snapshot":
            snapshot(to: s.rest)
        case "expect-card-title":
            guard a.count >= 1, let card = card(a[0], s) else { return }
            let expected = a.count > 1 ? String(s.rest.dropFirst(a[0].count + 1)) : ""
            if card.title != expected { fail(s, "card \(a[0]) title is \"\(card.title)\", expected \"\(expected)\"") }
            else { print("ok   card \(a[0]) title \"\(card.title)\"") }
        case "expect-card-notes":
            guard a.count >= 1, let card = card(a[0], s) else { return }
            let expected = a.count > 1 ? String(s.rest.dropFirst(a[0].count + 1)) : ""
            if card.body != expected { fail(s, "card \(a[0]) notes are \"\(card.body)\", expected \"\(expected)\"") }
            else { print("ok   card \(a[0]) notes") }
        case "expect-card-cell":
            guard a.count >= 3, let card = card(a[0], s) else { return }
            let expected = "\(a[1]) \(a[2])", actual = "\(card.cell.col) \(card.cell.row)"
            if actual != expected { fail(s, "card \(a[0]) is at \(actual), expected \(expected)") }
            else { print("ok   card \(a[0]) at \(actual)") }
        case "expect-cards":
            let n = app.active?.cards.count ?? 0
            if String(n) != a.first { fail(s, "\(n) cards, expected \(a.first ?? "?")") } else { print("ok   \(n) cards") }
        case "expect-links":
            let n = app.active?.links.count ?? 0
            if String(n) != a.first { fail(s, "\(n) links, expected \(a.first ?? "?")") } else { print("ok   \(n) links") }
        case "expect-selected":
            let n = app.active?.selection.count ?? 0
            if String(n) != a.first { fail(s, "\(n) selected, expected \(a.first ?? "?")") } else { print("ok   \(n) selected") }
        case "expect-editing":
            let editing = canvas.editingCard != nil
            if editing != (a.first == "yes") { fail(s, "editing is \(editing)") } else { print("ok   editing \(editing)") }
        case "expect-home":
            if app.showingHome != (a.first == "yes") { fail(s, "home is \(app.showingHome)") } else { print("ok   home \(app.showingHome)") }
        case "quit":
            finish()
        default:
            fail(s, "unknown command \(s.verb)")
        }
    }

    // MARK: - Events

    private func point(_ a: [String]) -> CGPoint? {
        guard a.count >= 2, let x = Double(a[0]), let y = Double(a[1]) else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// Window coordinates with the origin at the top-left, as scripts use them.
    private func windowPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: (window?.contentView?.bounds.height ?? 0) - p.y)
    }

    private func card(_ index: String, _ step: Step) -> Card? {
        guard let i = Int(index), let doc = app.active, doc.cards.indices.contains(i) else {
            fail(step, "no card \(index)")
            return nil
        }
        return doc.cards[i]
    }

    private func cardCenter(_ index: String, _ step: Step) -> CGPoint? {
        guard let card = card(index, step), let contentView = window?.contentView else { return nil }
        let r = Board.rect(card.cell)
        let inWindow = canvas.board.convert(CGPoint(x: r.midX, y: r.minY + CardLayout.titleTop + 6), to: nil)
        return CGPoint(x: inWindow.x, y: contentView.bounds.height - inWindow.y)
    }

    /// Window point (top-left origin) of a cell's center on the board.
    private func cellCenter(_ cell: Cell) -> CGPoint {
        let r = Board.rect(cell)
        let inWindow = canvas.board.convert(CGPoint(x: r.midX, y: r.midY), to: nil)
        return CGPoint(x: inWindow.x, y: (window?.contentView?.bounds.height ?? 0) - inWindow.y)
    }

    /// Inserts a press, a dozen moves and a release, one per tick, after the current step.
    private func queueDrag(from: CGPoint, to: CGPoint, flags: NSEvent.ModifierFlags, line: Int) {
        func step(_ type: NSEvent.EventType, _ p: CGPoint) -> Step {
            Step(verb: "_mouse", args: ["\(p.x)", "\(p.y)", "\(type.rawValue)", "\(flags.rawValue)"], rest: "", line: line)
        }
        var queued = [step(.leftMouseDown, from)]
        for t in 1...12 {
            let f = CGFloat(t) / 12
            queued.append(step(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f)))
        }
        queued.append(step(.leftMouseUp, to))
        steps.insert(contentsOf: queued, at: next)
    }

    private func click(at p: CGPoint, count: Int, right: Bool) {
        for n in 1...count {
            mouse(right ? .rightMouseDown : .leftMouseDown, at: p, clicks: n)
            mouse(right ? .rightMouseUp : .leftMouseUp, at: p, clicks: n)
        }
    }

    private func mouse(_ type: NSEvent.EventType, at p: CGPoint, clicks: Int, flags: NSEvent.ModifierFlags = []) {
        guard let window else { return }
        guard let event = NSEvent.mouseEvent(with: type, location: windowPoint(p), modifierFlags: flags,
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                             clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1) else { return }
        NSApp.sendEvent(event)
    }

    private func key(code: UInt16, characters: String, flags: NSEvent.ModifierFlags) {
        guard let window else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil,
                                               characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) else { continue }
            NSApp.sendEvent(event)
        }
    }

    private func snapshot(to path: String) {
        guard let window else { return }
        // Captures only this window, never the rest of the screen.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
        do {
            try process.run()
            process.waitUntilExit()
            print("ok   snapshot \(path)")
        } catch {
            print("fail snapshot: \(error.localizedDescription)")
            failures += 1
        }
    }

    // Virtual key codes of the ANSI layout.
    private static let letters: [Character: UInt16] = {
        let keys = Array("asdfhgzxcv\u{1}bqweryt123465=97-80]ou[ip\u{1}lj'k;\\,/nm.")
        var map: [Character: UInt16] = [:]
        for (i, c) in keys.enumerated() where c != "\u{1}" { map[c] = UInt16(i) }
        map[" "] = 49
        return map
    }()

    private static func keyCode(for c: Character) -> UInt16 {
        letters[Character(c.lowercased())] ?? 0
    }

    private static func namedKey(_ name: String) -> (UInt16, String)? {
        switch name.lowercased() {
        case "return", "enter": (36, "\r")
        case "tab": (48, "\t")
        case "space": (49, " ")
        case "delete", "backspace": (51, "\u{7f}")
        case "escape", "esc": (53, "\u{1b}")
        case "left": (123, String(UnicodeScalar(NSLeftArrowFunctionKey)!))
        case "right": (124, String(UnicodeScalar(NSRightArrowFunctionKey)!))
        case "down": (125, String(UnicodeScalar(NSDownArrowFunctionKey)!))
        case "up": (126, String(UnicodeScalar(NSUpArrowFunctionKey)!))
        default:
            if name.count == 1, let c = name.first, let code = letters[Character(c.lowercased())] { (code, name.lowercased()) }
            else { nil }
        }
    }
}
