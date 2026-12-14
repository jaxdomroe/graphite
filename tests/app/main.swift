// Unit tests for the app's front-end logic. Self-contained, like the core
// tests: a test is a named closure, and every check that fails is reported
// with its line before the run exits with a failure code.

import AppKit
import CoreGraphics
@testable import GraphiteKit

nonisolated(unsafe) var checks = 0
nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var tests: [(name: String, run: @MainActor () -> Void)] = []

func check(_ condition: @autoclosure () -> Bool, _ detail: @autoclosure () -> String = "",
           file: StaticString = #fileID, line: UInt = #line) {
    checks += 1
    if !condition() {
        failures += 1
        let note = detail()
        print("  FAILED \(file):\(line)\(note.isEmpty ? "" : "  \(note)")")
    }
}

func test(_ name: String, _ body: @escaping @MainActor () -> Void) {
    tests.append((name, body))
}

/// A small deterministic generator, so a failing case reproduces exactly.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state ^ (state >> 31)
    }
}

// MARK: - Board

test("board cells and points round-trip") {
    for col in 0..<6 {
        for row in 0..<6 {
            let cell = Cell(col, row)
            let r = Board.rect(cell)
            let center = CGPoint(x: r.midX, y: r.midY)
            check(Board.cell(at: center) == cell, "cell \(col),\(row)")
            check(Board.cardCell(at: center) == cell, "card cell \(col),\(row)")
        }
    }
}

test("board gutters belong to a cell but not to its card") {
    let r = Board.rect(Cell(0, 0))
    let gutter = CGPoint(x: r.maxX + Board.gutter.width / 2 - 1, y: r.midY)
    check(Board.cell(at: gutter) == Cell(0, 0))
    check(Board.cardCell(at: gutter) == nil)
    let past = CGPoint(x: r.maxX + Board.gutter.width / 2 + 1, y: r.midY)
    check(Board.cell(at: past) == Cell(1, 0))
    check(Board.cell(at: CGPoint(x: -500, y: -500)) == Cell(0, 0), "points before the board clamp to the first cell")
}

test("board drag deltas snap to the nearest cell") {
    let p = Board.pitch
    check(Board.cellDelta(for: CGSize(width: p.width * 0.4, height: p.height * 0.4)) == Cell(0, 0))
    check(Board.cellDelta(for: CGSize(width: p.width * 1.4, height: p.height * 0.6)) == Cell(1, 1))
    check(Board.cellDelta(for: CGSize(width: -p.width * 1.6, height: -p.height * 2.2)) == Cell(-2, -2))
}

test("board size leaves room to grow") {
    let size = Board.size(through: Cell(2, 1), spare: 3)
    let last = Board.rect(Cell(5, 4))
    check(size.width == last.maxX + Board.margin)
    check(size.height == last.maxY + Board.margin)
}

// MARK: - Link routing

/// True when `p` lies on the outline of `r`.
func onEdge(_ p: CGPoint, _ r: CGRect) -> Bool {
    let onSide = (p.x == r.minX || p.x == r.maxX) && p.y >= r.minY && p.y <= r.maxY
    let onCap = (p.y == r.minY || p.y == r.maxY) && p.x >= r.minX && p.x <= r.maxX
    return onSide || onCap
}

/// True when the axis-aligned segment passes through the inside of `r`.
func crosses(_ a: CGPoint, _ b: CGPoint, _ r: CGRect) -> Bool {
    if a.y == b.y {
        return a.y > r.minY && a.y < r.maxY && max(a.x, b.x) > r.minX && min(a.x, b.x) < r.maxX
    }
    return a.x > r.minX && a.x < r.maxX && max(a.y, b.y) > r.minY && min(a.y, b.y) < r.maxY
}

test("links never cross a card") {
    var random = SeededRandom(state: 0x6772617068697465)
    for trial in 0..<2000 {
        var occupied = Set<Cell>()
        for col in 0..<6 {
            for row in 0..<5 where Int.random(in: 0..<10, using: &random) < 5 {
                occupied.insert(Cell(col, row))
            }
        }
        let a = Cell(Int.random(in: 0..<6, using: &random), Int.random(in: 0..<5, using: &random))
        let b = Cell(Int.random(in: 0..<6, using: &random), Int.random(in: 0..<5, using: &random))
        guard a != b else { continue }
        occupied.formUnion([a, b])

        let route = LinkRouter.route(from: a, to: b, occupied: occupied)
        let label = "trial \(trial): \(a.col),\(a.row) to \(b.col),\(b.row)"
        check(route.count >= 2, label)
        guard let first = route.first, let last = route.last else { continue }
        check(onEdge(first, Board.rect(a)), "starts on the source card, \(label)")
        check(onEdge(last, Board.rect(b)), "ends on the target card, \(label)")
        for i in 0..<(route.count - 1) {
            let p = route[i], q = route[i + 1]
            check(p.x == q.x || p.y == q.y, "segment \(i) is not straight, \(label)")
            for cell in occupied where crosses(p, q, Board.rect(cell)) {
                check(false, "segment \(i) crosses card \(cell.col),\(cell.row), \(label)")
            }
        }
    }
}

test("neighbours in a row link with one straight line") {
    let route = LinkRouter.route(from: Cell(0, 0), to: Cell(1, 0), occupied: [Cell(0, 0), Cell(1, 0)])
    check(route.count == 2)
    check(route.first?.y == route.last?.y)
}

test("link labels sit on the longest segment") {
    let points = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 100)]
    check(LinkRouter.labelPoint(points) == CGPoint(x: 10, y: 50))
    check(LinkRouter.distance(from: CGPoint(x: 5, y: 5), to: points) == 5)
    check(LinkRouter.distance(from: .zero, to: [CGPoint(x: 1, y: 1)]) == .infinity)
}

// MARK: - Commands

test("command titles are unique") {
    var seen: [String: Command] = [:]
    for c in Command.allCases {
        check(!c.info.title.isEmpty, "\(c) has no title")
        if let other = seen[c.info.title] { check(false, "\(c) and \(other) share \"\(c.info.title)\"") }
        seen[c.info.title] = c
    }
}

test("command shortcuts are unique") {
    let bound = Command.allCases.compactMap { c in c.info.shortcut.map { (c, $0) } }
    for i in bound.indices {
        for j in bound.indices where j > i && bound[i].1 == bound[j].1 {
            check(false, "\(bound[i].0) and \(bound[j].0) share \(bound[i].1.display)")
        }
    }
}

test("shortcuts match the characters the keyboard sends") {
    check(Shortcut.cmd("k").menuKeyEquivalent == "k")
    check(Shortcut.shiftCmd("z").menuKeyEquivalent == "Z")
    check(Shortcut.shiftCmd("]").menuKeyEquivalent == "}")
    check(Shortcut.shiftCmd("[").menuKeyEquivalent == "{")
    check(Shortcut(.returnKey).menuKeyEquivalent == "\r")
    check(Shortcut.shiftCmd("b").display == "⇧⌘B")
    check(Shortcut.altCmd("4").display == "⌥⌘4")
    check(Shortcut.cmd("k").isMenuShortcut)
    check(!Shortcut(.tab).isMenuShortcut)
}

test("the shortcuts reference lists every shortcut") {
    guard CommandLine.arguments.count > 1,
          let reference = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8) else {
        return check(false, "pass the path of docs/SHORTCUTS.md")
    }
    for c in Command.allCases {
        guard let shortcut = c.info.shortcut else { continue }
        let row = "| \(c.info.title) | \(shortcut.display) |"
        check(reference.contains(row), "\(c.info.group.rawValue): \(row)")
    }
}

// MARK: - Markdown

test("markdown splits into blocks") {
    let text = """
    # Title

    Some text
    over two lines
    - one
    * two
    3. three
    ```
    let x = 1
      indented
    ```
    after
    """
    let blocks = MarkdownText.blocks(text)
    check(blocks == [
        .heading("Title"),
        .paragraph("Some text\nover two lines"),
        .bullet("one", marker: "•"),
        .bullet("two", marker: "•"),
        .bullet("three", marker: "3."),
        .code("let x = 1\n  indented"),
        .paragraph("after"),
    ], "\(blocks)")
}

test("markdown keeps an unclosed code block") {
    check(MarkdownText.blocks("```\nabc") == [.code("abc")])
    check(MarkdownText.blocks("") == [])
    check(MarkdownText.blocks("#nospace") == [.paragraph("#nospace")])
}

// MARK: - Document

test("a new graph starts with one empty card") {
    let doc = DocumentModel()
    check(doc.cards.count == 1)
    check(doc.cards.first?.title == "")
    check(doc.isBlank)
    check(!doc.dirty)
}

test("typing into a card is one undo step") {
    let doc = DocumentModel()
    guard let id = doc.cards.first?.id else { return check(false, "no card") }
    for prefix in ["L", "Lo", "Log", "Login"] { doc.setTitle(id, prefix) }
    check(doc.card(id)?.title == "Login")
    check(doc.dirty)
    doc.undo()
    check(doc.card(id)?.title == "", "undo removes the whole word")
    doc.redo()
    check(doc.card(id)?.title == "Login")
}

test("connected cards link and lay out to the right") {
    let doc = DocumentModel()
    guard let a = doc.cards.first?.id, let b = doc.addConnectedCard(from: a) else { return check(false, "no card") }
    check(doc.cards.count == 2)
    check(doc.links.count == 1)
    check(doc.outgoing(a).first?.to == b)
    if let ca = doc.card(a)?.cell, let cb = doc.card(b)?.cell {
        check(cb.col > ca.col, "the new card goes after its source")
    }
    check(doc.step(of: a) == 1 && doc.step(of: b) == 2, "build order follows the link, counting from 1")
    check(!doc.connect(a, b), "a link is only made once")
}

test("a drag moves cards as one undo step") {
    let doc = DocumentModel()
    guard let id = doc.cards.first?.id, let start = doc.card(id)?.cell else { return check(false, "no card") }
    check(doc.move([id], by: Cell(1, 0), coalesce: "drag"))
    check(doc.move([id], by: Cell(1, 1), coalesce: "drag"))
    check(doc.card(id)?.cell == Cell(start.col + 2, start.row + 1))
    doc.undo()
    check(doc.card(id)?.cell == start)
}

test("deleting a card removes its links and undo restores both") {
    let doc = DocumentModel()
    guard let a = doc.cards.first?.id, let b = doc.addConnectedCard(from: a) else { return check(false, "no card") }
    doc.delete([b])
    check(doc.cards.count == 1)
    check(doc.links.isEmpty)
    doc.undo()
    check(doc.cards.count == 2)
    check(doc.links.count == 1)
}

test("copy and paste keeps cards and the links between them") {
    let doc = DocumentModel()
    guard let a = doc.cards.first?.id, let b = doc.addConnectedCard(from: a) else { return check(false, "no card") }
    doc.setTitle(a, "Source")
    doc.setTitle(b, "Target")
    let text = doc.copy([a, b])
    check(!text.isEmpty)

    let other = DocumentModel()
    let pasted = other.paste(text, at: Cell(0, 2))
    check(pasted.count == 2)
    check(Set(pasted.compactMap { other.card($0)?.title }) == ["Source", "Target"])
    check(other.links.count == 1)
}

// MARK: - Run

MainActor.assumeIsolated {
    for t in tests {
        let before = failures
        t.run()
        print("\(failures == before ? "ok  " : "FAIL") \(t.name)")
    }
}
print("\(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
