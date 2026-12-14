import CoreGraphics
import Foundation

/// Converts between board cells and points. The board is a fixed grid: every
/// card is the same size and sits centered in its cell, with gutters between
/// cells where links run.
public enum Board {
    public static let cardSize = CGSize(width: 232, height: 120)
    public static let gutter = CGSize(width: 56, height: 28)
    /// Empty space around the top-left cell.
    public static let margin: CGFloat = 40
    public static let pitch = CGSize(width: cardSize.width + gutter.width, height: cardSize.height + gutter.height)
    public static let cornerRadius: CGFloat = 5

    /// The card rectangle of a cell, in board points (origin top-left).
    public static func rect(_ cell: Cell) -> CGRect {
        CGRect(x: margin + CGFloat(cell.col) * pitch.width, y: margin + CGFloat(cell.row) * pitch.height,
               width: cardSize.width, height: cardSize.height)
    }

    /// The cell whose area (card plus half the gutters around it) holds `p`.
    public static func cell(at p: CGPoint) -> Cell {
        let col = Int(((p.x - margin + gutter.width / 2) / pitch.width).rounded(.down))
        let row = Int(((p.y - margin + gutter.height / 2) / pitch.height).rounded(.down))
        return Cell(max(0, col), max(0, row))
    }

    /// The cell under `p` only when `p` is on the card area itself.
    public static func cardCell(at p: CGPoint) -> Cell? {
        let c = cell(at: p)
        return rect(c).contains(p) ? c : nil
    }

    /// The nearest whole-cell offset for a drag of `delta` points.
    public static func cellDelta(for delta: CGSize) -> Cell {
        Cell(Int((delta.width / pitch.width).rounded()), Int((delta.height / pitch.height).rounded()))
    }

    /// The board area needed to show cells up to `maxCell`, plus room to grow.
    public static func size(through maxCell: Cell, spare: Int = 3) -> CGSize {
        let r = rect(Cell(maxCell.col + spare, maxCell.row + spare))
        return CGSize(width: r.maxX + margin, height: r.maxY + margin)
    }

    // Gutter lines: the centerlines of the gaps around a cell.
    static func gutterRight(_ col: Int) -> CGFloat { rect(Cell(col, 0)).maxX + gutter.width / 2 }
    static func gutterLeft(_ col: Int) -> CGFloat { rect(Cell(col, 0)).minX - gutter.width / 2 }
    static func gutterBelow(_ row: Int) -> CGFloat { rect(Cell(0, row)).maxY + gutter.height / 2 }
    static func gutterAbove(_ row: Int) -> CGFloat { rect(Cell(0, row)).minY - gutter.height / 2 }
}

/// Routes links between cards as orthogonal paths that stay in the gutters,
/// so a line never crosses a card.
public enum LinkRouter {
    /// The route as a polyline: first point on the source card's edge, last on
    /// the target's. `occupied` holds every cell that has a card.
    public static func route(from a: Cell, to b: Cell, occupied: Set<Cell>) -> [CGPoint] {
        let ra = Board.rect(a), rb = Board.rect(b)
        let fromRight = CGPoint(x: ra.maxX, y: ra.midY)
        let toLeft = CGPoint(x: rb.minX, y: rb.midY)

        func rowClear(_ row: Int, _ c0: Int, _ c1: Int) -> Bool {
            guard c0 + 1 <= c1 - 1 else { return true }
            return (c0 + 1...c1 - 1).allSatisfy { !occupied.contains(Cell($0, row)) }
        }
        func colClear(_ col: Int, _ r0: Int, _ r1: Int) -> Bool {
            let lo = min(r0, r1), hi = max(r0, r1)
            guard lo + 1 <= hi - 1 else { return true }
            return (lo + 1...hi - 1).allSatisfy { !occupied.contains(Cell(col, $0)) }
        }

        if b.col > a.col {
            let gx1 = Board.gutterRight(a.col), gx2 = Board.gutterLeft(b.col)
            if a.row == b.row && rowClear(a.row, a.col, b.col) { return [fromRight, toLeft] }
            if rowClear(b.row, a.col, b.col) {
                return [fromRight, CGPoint(x: gx1, y: ra.midY), CGPoint(x: gx1, y: rb.midY), toLeft]
            }
            if rowClear(a.row, a.col, b.col) {
                return [fromRight, CGPoint(x: gx2, y: ra.midY), CGPoint(x: gx2, y: rb.midY), toLeft]
            }
            let gy = b.row > a.row ? Board.gutterAbove(b.row) : Board.gutterBelow(b.row)
            return [fromRight, CGPoint(x: gx1, y: ra.midY), CGPoint(x: gx1, y: gy), CGPoint(x: gx2, y: gy),
                    CGPoint(x: gx2, y: rb.midY), toLeft]
        }
        if b.col == a.col {
            if b.row > a.row && colClear(a.col, a.row, b.row) {
                return [CGPoint(x: ra.midX, y: ra.maxY), CGPoint(x: rb.midX, y: rb.minY)]
            }
            if b.row < a.row && colClear(a.col, a.row, b.row) {
                return [CGPoint(x: ra.midX, y: ra.minY), CGPoint(x: rb.midX, y: rb.maxY)]
            }
            let gx = Board.gutterRight(a.col)
            return [fromRight, CGPoint(x: gx, y: ra.midY), CGPoint(x: gx, y: rb.midY), CGPoint(x: rb.maxX, y: rb.midY)]
        }
        // Backwards: out to the right, along the gutter below both rows, and
        // into the target from its left.
        let gx1 = Board.gutterRight(a.col), gx2 = Board.gutterLeft(b.col)
        let gy = Board.gutterBelow(max(a.row, b.row))
        return [fromRight, CGPoint(x: gx1, y: ra.midY), CGPoint(x: gx1, y: gy), CGPoint(x: gx2, y: gy),
                CGPoint(x: gx2, y: rb.midY), toLeft]
    }

    /// The polyline with rounded bends, ready to stroke.
    public static func path(_ points: [CGPoint], radius: CGFloat = 6) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count > 2 {
            for i in 1..<(points.count - 1) {
                let p0 = points[i - 1], p1 = points[i], p2 = points[i + 1]
                let r = min(radius, distance(p0, p1) / 2, distance(p1, p2) / 2)
                path.addArc(tangent1End: p1, tangent2End: p2, radius: max(0, r))
            }
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    /// Distance from `p` to the polyline.
    public static func distance(from p: CGPoint, to points: [CGPoint]) -> CGFloat {
        guard points.count > 1 else { return .infinity }
        var best = CGFloat.infinity
        for i in 0..<(points.count - 1) { best = min(best, segmentDistance(p, points[i], points[i + 1])) }
        return best
    }

    /// The midpoint of the longest segment, where a label reads best.
    public static func labelPoint(_ points: [CGPoint]) -> CGPoint {
        guard points.count > 1 else { return points.first ?? .zero }
        var best = (0, CGFloat(-1))
        for i in 0..<(points.count - 1) {
            let d = distance(points[i], points[i + 1])
            if d > best.1 { best = (i, d) }
        }
        let a = points[best.0], b = points[best.0 + 1]
        return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

    static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return distance(p, a) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return distance(p, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}
