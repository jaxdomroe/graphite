import Foundation
import GraphiteCore

public typealias CardID = UInt32
public typealias LinkID = UInt32

/// A position on the board: column 0, row 0 is the top-left cell.
public struct Cell: Hashable, Sendable, CustomStringConvertible {
    public var col: Int
    public var row: Int

    public init(_ col: Int, _ row: Int) {
        self.col = col
        self.row = row
    }

    init(_ c: GRCell) { self.init(Int(c.col), Int(c.row)) }
    var c: GRCell { GRCell(col: Int32(col), row: Int32(row)) }

    public static func + (a: Cell, b: Cell) -> Cell { Cell(a.col + b.col, a.row + b.row) }
    public static func - (a: Cell, b: Cell) -> Cell { Cell(a.col - b.col, a.row - b.row) }
    public var description: String { "(\(col), \(row))" }
}

public enum CardStatus: UInt8, CaseIterable, Sendable {
    case todo = 0, active, done, blocked

    public var title: String {
        switch self {
        case .todo: "To Do"
        case .active: "In Progress"
        case .done: "Done"
        case .blocked: "Blocked"
        }
    }

    public var symbol: String {
        switch self {
        case .todo: "circle"
        case .active: "circle.dotted.circle"
        case .done: "checkmark.circle.fill"
        case .blocked: "exclamationmark.octagon.fill"
        }
    }
}

/// The functional role of a card, which drives its color.
public struct Category: Hashable, Identifiable, Sendable {
    public let index: Int
    public let key: String
    public let title: String
    public let summary: String
    /// 0xRRGGBB, tuned for dark backgrounds; see Theme for the light variant.
    public let rgb: UInt32

    public var id: Int { index }

    public static let all: [Category] = (0..<gr_category_count()).map { i in
        Category(index: i,
                 key: String(cString: gr_category_key(i)),
                 title: String(cString: gr_category_label(i)),
                 summary: String(cString: gr_category_summary(i)),
                 rgb: gr_category_color(i))
    }

    public static func at(_ index: Int) -> Category { all.indices.contains(index) ? all[index] : all[0] }

    /// The category the local classifier picks for this text.
    public static func classify(title: String, body: String) -> Category { at(Int(gr_classify(title, body))) }
}

public struct Card: Identifiable, Equatable, Sendable {
    public let id: CardID
    public var title: String
    public var body: String
    public var category: Int
    public var categoryLocked: Bool
    public var customColor: UInt32?
    public var cell: Cell
    public var status: CardStatus
    public var statusNote: String

    init(_ c: GRCard) {
        id = c.id
        title = String(cString: c.title)
        body = String(cString: c.body)
        category = Int(c.category)
        categoryLocked = c.categoryLocked
        customColor = c.hasColor ? c.color : nil
        cell = Cell(c.cell)
        status = CardStatus(rawValue: c.status) ?? .todo
        statusNote = String(cString: c.statusNote)
    }

    public var displayTitle: String { title.isEmpty ? "Untitled" : title }
    /// The color the card is drawn with: its own, else its category's.
    public var rgb: UInt32 { customColor ?? Category.at(category).rgb }
}

public struct Link: Identifiable, Equatable, Sendable {
    public let id: LinkID
    public let from: CardID
    public let to: CardID
    public var label: String

    init(_ e: GREdge) {
        id = e.id
        from = e.from
        to = e.to
        label = String(cString: e.label)
    }
}

/// Copies an owned C string and releases it.
func takeString(_ p: UnsafeMutablePointer<CChar>?) -> String {
    guard let p else { return "" }
    defer { gr_free(p) }
    return String(cString: p)
}

extension Array where Element == CardID {
    func withIDs<R>(_ body: (UnsafePointer<UInt32>?, Int) -> R) -> R {
        withUnsafeBufferPointer { body($0.baseAddress, $0.count) }
    }
}
