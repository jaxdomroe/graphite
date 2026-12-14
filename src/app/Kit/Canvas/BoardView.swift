import AppKit

/// The board: draws the active graph's cards and links and turns pointer and
/// keyboard input into edits. It is the document view of a magnifying scroll
/// view, so everything here is in board points with the origin top-left.
@MainActor
final class BoardView: NSView {
    weak var app: AppModel?
    private(set) var document: DocumentModel?
    private var observer: UUID?

    var showLinkLabels = true {
        didSet { if oldValue != showLinkLabels { needsDisplay = true } }
    }

    // Rebuilt whenever the document changes.
    private var cellMap: [Cell: CardID] = [:]
    private var routes: [(link: Link, points: [CGPoint])] = []

    private enum PressKind { case plain, extend }

    private enum Gesture {
        case none
        /// Button down on a card; becomes a click, a move or a connection.
        case press(card: CardID, start: CGPoint, kind: PressKind)
        case move(ids: [CardID], anchor: CardID, anchorStart: Cell, start: CGPoint, lastTarget: Cell, key: String)
        case connect(from: CardID, point: CGPoint, target: CardID?)
        case marquee(start: CGPoint, current: CGPoint, base: [CardID])
        case pan(start: CGPoint, origin: CGPoint)
    }

    private var gesture: Gesture = .none
    private var hoverCard: CardID?
    private var hoverHandle = false
    private var spaceDown = false
    private(set) var pointer: CGPoint?

    private var activePhase: CGFloat = 0
    private var activeTimer: Timer?

    private(set) var editor: CardEditor?
    private var labelEditor: LinkLabelEditor?
    private var colorCache: [UInt32: NSColor] = [:]
    private var symbolCache: [String: NSImage] = [:]

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel("Graph")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Document

    func setDocument(_ doc: DocumentModel?) {
        guard doc !== document else { return }
        endEditing(restoreFocus: false)
        endLabelEditing(commit: true)
        if let observer, let document { document.stopObserving(observer) }
        observer = nil
        document = doc
        gesture = .none
        hoverCard = nil
        if let doc {
            observer = doc.observe { [weak self] in
                MainActor.assumeIsolated { self?.documentChanged() }
            }
        }
        documentChanged()
    }

    private func documentChanged() {
        rebuildCaches()
        updateSize()
        if let editor {
            if let card = document?.card(editor.cardID) {
                editor.frame = Board.rect(card.cell)
            } else {
                endEditing()
            }
        }
        updateActiveTimer()
        needsDisplay = true
    }

    private func rebuildCaches() {
        cellMap.removeAll(keepingCapacity: true)
        routes.removeAll(keepingCapacity: true)
        guard let doc = document else { return }
        var cellOf: [CardID: Cell] = [:]
        for card in doc.cards {
            cellMap[card.cell] = card.id
            cellOf[card.id] = card.cell
        }
        let occupied = Set(cellMap.keys)
        for link in doc.links {
            guard let a = cellOf[link.from], let b = cellOf[link.to] else { continue }
            routes.append((link, LinkRouter.route(from: a, to: b, occupied: occupied)))
        }
    }

    /// Keeps the board at least as large as the visible area, with room to grow.
    func updateSize() {
        var size = Board.size(through: document?.extent?.max ?? Cell(0, 0))
        if let clip = enclosingScrollView?.contentView {
            size.width = max(size.width, clip.bounds.maxX)
            size.height = max(size.height, clip.bounds.maxY)
            size.width = max(size.width, clip.bounds.width)
            size.height = max(size.height, clip.bounds.height)
        }
        size = CGSize(width: ceil(size.width), height: ceil(size.height))
        if frame.size != size { setFrameSize(size) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        symbolCache.removeAll()
        needsDisplay = true
    }

    // MARK: - Hit testing

    func cardID(at p: CGPoint) -> CardID? {
        guard let cell = Board.cardCell(at: p) else { return nil }
        return cellMap[cell]
    }

    private func handleRect(_ cell: Cell) -> CGRect {
        let r = Board.rect(cell)
        return CGRect(x: r.maxX - 5, y: r.midY - 5, width: 10, height: 10)
    }

    /// The card whose link handle is under `p`. Handles show on hovered and selected cards.
    private func handleHit(_ p: CGPoint) -> CardID? {
        guard let doc = document else { return nil }
        let slop = 4 / magnification
        for id in Set(doc.selection + (hoverCard.map { [$0] } ?? [])) {
            guard let card = doc.card(id) else { continue }
            if handleRect(card.cell).insetBy(dx: -slop, dy: -slop).contains(p) { return id }
        }
        return nil
    }

    private func linkID(at p: CGPoint) -> LinkID? {
        let tolerance = max(4, 5 / magnification)
        var best: (LinkID, CGFloat)?
        for route in routes {
            let d = LinkRouter.distance(from: p, to: route.points)
            if d <= tolerance, d < (best?.1 ?? .infinity) { best = (route.link.id, d) }
        }
        return best?.0
    }

    private var magnification: CGFloat { enclosingScrollView?.magnification ?? 1 }

    var pointerCell: Cell? {
        guard let pointer, visibleRect.contains(pointer) else { return nil }
        return Board.cell(at: pointer)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        Theme.NS.canvas.setFill()
        dirtyRect.fill()
        guard let doc = document else { return }

        drawLinks(doc, in: dirtyRect)
        var lifted: Set<CardID> = []
        if case .move(let ids, _, _, _, _, _) = gesture { lifted = Set(ids) }
        for card in doc.cards where !lifted.contains(card.id) {
            let r = Board.rect(card.cell)
            if r.insetBy(dx: -8, dy: -8).intersects(dirtyRect) { drawCard(card, in: r, doc: doc, lifted: false) }
        }
        // Cards being dragged draw last, above their neighbors.
        for card in doc.cards where lifted.contains(card.id) {
            drawCard(card, in: Board.rect(card.cell), doc: doc, lifted: true)
        }
        drawGesture(doc)
    }

    private func color(_ rgb: UInt32) -> NSColor {
        if let c = colorCache[rgb] { return c }
        let c = Theme.nsColor(rgb: rgb)
        colorCache[rgb] = c
        return c
    }

    private func drawLinks(_ doc: DocumentModel, in dirtyRect: CGRect) {
        let selected = Set(doc.selection)
        var normal: [(Link, [CGPoint])] = []
        var related: [(Link, [CGPoint])] = []
        var chosen: [(Link, [CGPoint])] = []
        for (link, points) in routes {
            if link.id == doc.selectedLink {
                chosen.append((link, points))
            } else if selected.contains(link.from) || selected.contains(link.to) {
                related.append((link, points))
            } else {
                normal.append((link, points))
            }
        }
        for (link, points) in normal { drawLink(link, points, color: Theme.NS.link, width: 1.25, dirtyRect) }
        let accent = Theme.NS.accent
        for (link, points) in related { drawLink(link, points, color: accent.withAlphaComponent(0.85), width: 1.5, dirtyRect) }
        for (link, points) in chosen { drawLink(link, points, color: accent, width: 2.25, dirtyRect) }
    }

    private func drawLink(_ link: Link, _ points: [CGPoint], color: NSColor, width: CGFloat, _ dirtyRect: CGRect) {
        guard points.count > 1 else { return }
        let path = LinkRouter.path(points)
        guard path.boundingBoxOfPath.insetBy(dx: -12, dy: -12).intersects(dirtyRect) else { return }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Stop the line at the arrowhead's base so it does not poke through the tip.
        let tip = points[points.count - 1], before = points[points.count - 2]
        let length = hypot(tip.x - before.x, tip.y - before.y)
        let ux = length > 0 ? (tip.x - before.x) / length : 1
        let uy = length > 0 ? (tip.y - before.y) / length : 0
        let arrow: CGFloat = 7 + width
        var shaft = points
        shaft[shaft.count - 1] = CGPoint(x: tip.x - ux * (arrow - 1), y: tip.y - uy * (arrow - 1))

        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineJoin(.round)
        ctx.addPath(LinkRouter.path(shaft))
        ctx.strokePath()

        let half = arrow * 0.5
        ctx.setFillColor(color.cgColor)
        ctx.move(to: tip)
        ctx.addLine(to: CGPoint(x: tip.x - ux * arrow - uy * half, y: tip.y - uy * arrow + ux * half))
        ctx.addLine(to: CGPoint(x: tip.x - ux * arrow + uy * half, y: tip.y - uy * arrow - ux * half))
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()

        if showLinkLabels, !link.label.isEmpty, labelEditor?.linkID != link.id {
            drawLinkLabel(link.label, at: LinkRouter.labelPoint(points), color: width > 1.5 ? color : Theme.NS.textSecondary)
        }
    }

    private func drawLinkLabel(_ text: String, at p: CGPoint, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: CardLayout.labelFont, .foregroundColor: color]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        let width = min(size.width, 160)
        let box = CGRect(x: p.x - width / 2 - 4, y: p.y - size.height / 2 - 1, width: width + 8, height: size.height + 2)
        Theme.NS.canvas.setFill()
        NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
        s.draw(with: CGRect(x: box.minX + 4, y: box.minY + 1, width: width, height: size.height),
               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private func drawCard(_ card: Card, in r: CGRect, doc: DocumentModel, lifted: Bool) {
        let selected = doc.isSelected(card.id)
        let editing = editor?.cardID == card.id
        var isTarget = false
        if case .connect(_, _, let target) = gesture { isTarget = target == card.id }
        let hovered = hoverCard == card.id
        let radius = Board.cornerRadius
        let shape = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)

        NSGraphicsContext.saveGraphicsState()
        if lifted {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.shadowBlurRadius = 10
            shadow.shadowOffset = NSSize(width: 0, height: -3)
            shadow.set()
        }
        Theme.NS.card.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        let tint = color(card.rgb)
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        tint.setFill()
        CGRect(x: r.minX, y: r.minY, width: CardLayout.stripeWidth, height: r.height).fill()
        if card.status == .active {
            let segment = r.width * 0.32
            let x = r.minX - segment + (r.width + segment) * activePhase
            Theme.NS.active.setFill()
            CGRect(x: x, y: r.maxY - 2, width: segment, height: 2).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        if selected || isTarget {
            Theme.NS.accent.setStroke()
            let ring = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: radius - 1, yRadius: radius - 1)
            ring.lineWidth = 2
            ring.stroke()
        } else {
            (hovered ? Theme.NS.cardBorderHover : Theme.NS.cardBorder).setStroke()
            let ring = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            ring.lineWidth = 1
            ring.stroke()
        }

        // Header: category on the left; status and build step on the right.
        let x = r.minX + CardLayout.inset
        let headerMid = r.minY + CardLayout.headerTop + CardLayout.headerHeight / 2
        var right = r.maxX - CardLayout.inset
        if let step = doc.step(of: card.id) {
            let s = NSAttributedString(string: "\(step)", attributes: [.font: CardLayout.stepFont,
                                                                     .foregroundColor: Theme.NS.textTertiary])
            let size = s.size()
            s.draw(at: CGPoint(x: right - size.width, y: headerMid - size.height / 2))
            right -= size.width + 6
        }
        if card.status != .todo, let image = symbol(card.status.symbol, color: Theme.nsStatusColor(card.status), size: 11) {
            let size = image.size
            image.draw(in: CGRect(x: right - size.width, y: headerMid - size.height / 2, width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            right -= size.width + 6
        }
        let category = NSAttributedString(string: Category.at(card.category).title,
                                          attributes: [.font: CardLayout.headerFont, .foregroundColor: tint])
        let catSize = category.size()
        category.draw(with: CGRect(x: x, y: headerMid - catSize.height / 2, width: max(0, right - x), height: catSize.height),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])

        // Title and notes. While editing, the editor shows them; only placeholders draw here.
        let frames = CardLayout.frames(title: editing ? (editor?.titleText ?? card.title) : card.title)
        let titleRect = frames.title.offsetBy(dx: r.minX, dy: r.minY)
        let notesRect = frames.notes.offsetBy(dx: r.minX, dy: r.minY)
        let notesHeight = floor(notesRect.height / CardLayout.notesLineHeight) * CardLayout.notesLineHeight
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]

        if editing {
            if editor?.titleText.isEmpty ?? true {
                NSAttributedString(string: "Title", attributes: CardLayout.titleAttributes(Theme.NS.textTertiary))
                    .draw(with: titleRect, options: options)
            }
            if editor?.notesText.isEmpty ?? true {
                NSAttributedString(string: "Notes", attributes: CardLayout.notesAttributes(Theme.NS.textTertiary))
                    .draw(with: CGRect(x: notesRect.minX, y: notesRect.minY, width: notesRect.width,
                                       height: CardLayout.notesLineHeight), options: options)
            }
        } else {
            let title = card.title.isEmpty ? "Untitled" : card.title
            let titleColor = card.title.isEmpty ? Theme.NS.textTertiary : Theme.NS.text
            NSAttributedString(string: title, attributes: CardLayout.titleAttributes(titleColor))
                .draw(with: titleRect, options: options)
            var notes = card.body
            var notesColor = Theme.NS.textSecondary
            if card.status == .blocked, !card.statusNote.isEmpty {
                notes = card.statusNote
                notesColor = Theme.NS.blocked
            }
            if !notes.isEmpty, notesHeight > 0 {
                NSAttributedString(string: notes, attributes: CardLayout.notesAttributes(notesColor))
                    .draw(with: CGRect(x: notesRect.minX, y: notesRect.minY, width: notesRect.width, height: notesHeight),
                          options: options)
            }
        }

        // The link handle on the right edge.
        if (hovered || selected), !editing, !lifted, isIdleOrConnecting {
            let h = handleRect(card.cell)
            let dot = NSBezierPath(ovalIn: h)
            Theme.NS.card.setFill()
            dot.fill()
            (hoverHandle && hovered ? Theme.NS.accent : Theme.NS.cardBorderHover).setStroke()
            dot.lineWidth = 1.5
            dot.stroke()
        }
    }

    private var isIdleOrConnecting: Bool {
        switch gesture {
        case .none, .connect, .press: true
        default: false
        }
    }

    private func drawGesture(_ doc: DocumentModel) {
        switch gesture {
        case .connect(let from, let point, let target):
            guard let source = doc.card(from) else { return }
            let r = Board.rect(source.cell)
            let start = CGPoint(x: r.maxX, y: r.midY)
            var end = point
            if let target, let t = doc.card(target) {
                let tr = Board.rect(t.cell)
                end = CGPoint(x: tr.minX, y: tr.midY)
            }
            let line = NSBezierPath()
            line.move(to: start)
            line.line(to: end)
            line.lineWidth = 1.5
            line.setLineDash([5, 3], count: 2, phase: 0)
            Theme.NS.accent.setStroke()
            line.stroke()
            let dot = NSBezierPath(ovalIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6))
            Theme.NS.accent.setFill()
            dot.fill()
        case .marquee(let start, let current, _):
            let rect = CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                              width: abs(current.x - start.x), height: abs(current.y - start.y))
            Theme.NS.accent.withAlphaComponent(0.08).setFill()
            rect.fill()
            let outline = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            outline.lineWidth = 1
            Theme.NS.accent.withAlphaComponent(0.7).setStroke()
            outline.stroke()
        default:
            break
        }
    }

    /// An SF Symbol tinted with a color resolved for the current appearance.
    private func symbol(_ name: String, color: NSColor, size: CGFloat) -> NSImage? {
        let resolved = color.usingColorSpace(.sRGB) ?? color
        let key = "\(name)|\(size)|\(resolved.redComponent)|\(resolved.greenComponent)|\(resolved.blueComponent)"
        if let cached = symbolCache[key] { return cached }
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [resolved]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        symbolCache[key] = image
        return image
    }

    // MARK: - Progress animation

    private func updateActiveTimer() {
        let anyActive = document?.cards.contains { $0.status == .active } ?? false
        if anyActive, activeTimer == nil {
            activeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tickActive() }
            }
        } else if !anyActive, let timer = activeTimer {
            timer.invalidate()
            activeTimer = nil
        }
    }

    private func tickActive() {
        guard let doc = document, window != nil else { return }
        activePhase += 1.0 / (30 * 1.6)
        if activePhase > 1 { activePhase -= 1 }
        for card in doc.cards where card.status == .active {
            let r = Board.rect(card.cell)
            setNeedsDisplay(CGRect(x: r.minX, y: r.maxY - 3, width: r.width, height: 3))
        }
    }

    // MARK: - Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        pointer = p
        updateHover(p)
    }

    override func mouseExited(with event: NSEvent) {
        pointer = nil
        setHover(nil, handle: false)
        NSCursor.arrow.set()
    }

    private func updateHover(_ p: CGPoint) {
        let handle = handleHit(p)
        let card = handle ?? cardID(at: p)
        setHover(card, handle: handle != nil)
        if spaceDown {
            NSCursor.openHand.set()
        } else if handle != nil {
            NSCursor.crosshair.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private func setHover(_ id: CardID?, handle: Bool) {
        guard id != hoverCard || handle != hoverHandle else { return }
        for old in [hoverCard, id].compactMap({ $0 }) {
            if let cell = document?.card(old)?.cell { setNeedsDisplay(Board.rect(cell).insetBy(dx: -8, dy: -8)) }
        }
        hoverCard = id
        hoverHandle = handle
    }

    override func mouseDown(with event: NSEvent) {
        guard let doc = document else { return }
        let p = convert(event.locationInWindow, from: nil)
        endLabelEditing(commit: true)
        if editor != nil { endEditing(restoreFocus: false) }
        window?.makeFirstResponder(self)
        let flags = event.modifierFlags

        if spaceDown {
            beginPan(event)
            return
        }
        if event.clickCount == 2 {
            doubleClick(at: p)
            return
        }
        if let id = handleHit(p) {
            gesture = .connect(from: id, point: p, target: nil)
            needsDisplay = true
            return
        }
        if let id = cardID(at: p) {
            if flags.contains(.command) {
                doc.toggleSelected(id)
                gesture = .none
            } else if flags.contains(.shift) {
                gesture = .press(card: id, start: p, kind: .extend)
            } else {
                if !doc.isSelected(id) { doc.selectOnly(id) }
                gesture = .press(card: id, start: p, kind: .plain)
            }
            return
        }
        if let link = linkID(at: p) {
            doc.selectLink(link)
            gesture = .none
            return
        }
        let extending = flags.contains(.shift) || flags.contains(.command)
        if !extending { doc.clearSelection() }
        gesture = .marquee(start: p, current: p, base: extending ? doc.selection : [])
    }

    override func mouseDragged(with event: NSEvent) {
        guard let doc = document else { return }
        let p = convert(event.locationInWindow, from: nil)
        pointer = p
        switch gesture {
        case .none:
            return
        case .press(let id, let start, let kind):
            guard hypot(p.x - start.x, p.y - start.y) > 4 / magnification, let card = doc.card(id) else { return }
            if kind == .extend {
                gesture = .connect(from: id, point: p, target: nil)
            } else {
                let ids = doc.isSelected(id) ? doc.selection : [id]
                gesture = .move(ids: ids, anchor: id, anchorStart: card.cell, start: start, lastTarget: card.cell,
                                key: "drag-" + UUID().uuidString)
            }
            mouseDragged(with: event)
        case .move(let ids, let anchor, let anchorStart, let start, let lastTarget, let key):
            let delta = Board.cellDelta(for: CGSize(width: p.x - start.x, height: p.y - start.y))
            let target = Cell(max(0, anchorStart.col + delta.col), max(0, anchorStart.row + delta.row))
            if target != lastTarget, let current = doc.card(anchor)?.cell {
                gesture = .move(ids: ids, anchor: anchor, anchorStart: anchorStart, start: start, lastTarget: target, key: key)
                if target != current { doc.move(ids, by: target - current, coalesce: key) }
            }
            autoscroll(with: event)
            needsDisplay = true
        case .connect(let from, _, _):
            var target = cardID(at: p)
            if target == from { target = nil }
            gesture = .connect(from: from, point: p, target: target)
            autoscroll(with: event)
            needsDisplay = true
        case .marquee(let start, _, let base):
            let rect = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            let hits = doc.cards.filter { Board.rect($0.cell).intersects(rect) }.map(\.id)
            doc.select(base + hits.filter { !base.contains($0) })
            gesture = .marquee(start: start, current: p, base: base)
            autoscroll(with: event)
            needsDisplay = true
        case .pan:
            continuePan(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let doc = document else { return }
        switch gesture {
        case .press(let id, _, let kind):
            // A click without a drag: extend toggles, a plain click narrows a multi-selection.
            if kind == .extend { doc.toggleSelected(id) } else { doc.selectOnly(id) }
        case .move:
            doc.breakCoalescing()
        case .connect(let from, _, let target):
            if let target, !doc.connect(from, target) { app?.flash("Those cards are already linked") }
        default:
            break
        }
        gesture = .none
        needsDisplay = true
        updateHover(convert(event.locationInWindow, from: nil))
    }

    private func doubleClick(at p: CGPoint) {
        guard let doc = document else { return }
        gesture = .none
        if let id = cardID(at: p), let card = doc.card(id) {
            let local = CGPoint(x: p.x - Board.rect(card.cell).minX, y: p.y - Board.rect(card.cell).minY)
            let field: CardEditor.Field = local.y >= CardLayout.frames(title: card.title).notes.minY ? .notes : .title
            beginEditing(id, field: field)
            return
        }
        if let link = linkID(at: p) {
            beginLabelEditing(link)
            return
        }
        let id = doc.addCard(near: Board.cell(at: p))
        beginEditing(id)
    }

    // Middle-button and space-bar panning.
    override func otherMouseDown(with event: NSEvent) { beginPan(event) }
    override func otherMouseDragged(with event: NSEvent) { continuePan(event) }
    override func otherMouseUp(with event: NSEvent) {
        gesture = .none
        NSCursor.arrow.set()
    }

    private func beginPan(_ event: NSEvent) {
        guard let clip = enclosingScrollView?.contentView else { return }
        gesture = .pan(start: event.locationInWindow, origin: clip.bounds.origin)
        NSCursor.closedHand.set()
    }

    private func continuePan(_ event: NSEvent) {
        guard case .pan(let start, let origin) = gesture, let scroll = enclosingScrollView else { return }
        let m = magnification
        let dx = (event.locationInWindow.x - start.x) / m
        let dy = (event.locationInWindow.y - start.y) / m
        let target = CGPoint(x: origin.x - dx, y: origin.y + dy)
        let clip = scroll.contentView
        clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: target, size: clip.bounds.size)).origin)
        scroll.reflectScrolledClipView(clip)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command), let scroll = enclosingScrollView {
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.1
            let m = (scroll.magnification * exp(delta)).clamped(scroll.minMagnification, scroll.maxMagnification)
            scroll.setMagnification(m, centeredAt: convert(event.locationInWindow, from: nil))
            return
        }
        super.scrollWheel(with: event)
    }

    // MARK: - Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let doc = document, let app else { return nil }
        endEditing(restoreFocus: false)
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        let menu = NSMenu()
        menu.autoenablesItems = false

        func add(_ c: Command, title: String? = nil) {
            menu.addItem(ActionItem(title ?? app.menuTitle(c), enabled: app.isEnabled(c)) { [weak app] in app?.perform(c) })
        }

        if let id = cardID(at: p) {
            if !doc.isSelected(id) { doc.selectOnly(id) }
            let selection = doc.selectedCards
            add(.editCard)
            add(.newConnectedCard)
            menu.addItem(.separator())
            add(.cut)
            add(.copy)
            add(.duplicate)
            add(.delete)
            menu.addItem(.separator())
            menu.addItem(CardMenus.submenu("Status", CardMenus.status(doc, selection)))
            menu.addItem(CardMenus.submenu("Category", CardMenus.category(doc, selection)))
            menu.addItem(CardMenus.submenu("Color", CardMenus.color(doc, selection)))
            if selection.count > 1 {
                menu.addItem(.separator())
                add(.linkSelected)
                add(.unlinkSelected)
                add(.tidySelection)
            }
            menu.addItem(.separator())
            add(.buildSelection)
        } else if let linkID = linkID(at: p) {
            doc.selectLink(linkID)
            menu.addItem(ActionItem("Edit Label…") { [weak self] in self?.beginLabelEditing(linkID) })
            add(.reverseLink)
            menu.addItem(ActionItem("Delete Link") { [weak doc] in doc?.deleteLink(linkID) })
        } else {
            let cell = Board.cell(at: p)
            menu.addItem(ActionItem("New Card Here") { [weak self, weak doc] in
                guard let self, let doc else { return }
                self.beginEditing(doc.addCard(near: cell))
            })
            let clip = NSPasteboard.general.string(forType: .string)
            menu.addItem(ActionItem("Paste Here", enabled: clip != nil) { [weak doc] in
                if let clip { doc?.paste(clip, at: cell) }
            })
            menu.addItem(.separator())
            menu.addItem(ActionItem("Insert Column Here") { [weak doc] in doc?.insertColumn(at: cell.col) })
            menu.addItem(ActionItem("Insert Row Here") { [weak doc] in doc?.insertRow(at: cell.row) })
            add(.compact)
            add(.tidyUp)
            menu.addItem(.separator())
            add(.zoomToFit)
        }
        return menu
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        guard let doc = document, let app else {
            super.keyDown(with: event)
            return
        }
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        switch Int(event.keyCode) {
        case 36, 76: // return, enter
            if flags.isEmpty, app.isEnabled(.editCard) { app.perform(.editCard); return }
        case 48: // tab
            if flags.isEmpty, app.isEnabled(.newConnectedCard) { app.perform(.newConnectedCard); return }
        case 51, 117: // delete, forward delete
            if flags.isEmpty || flags == .command { app.perform(.delete); return }
        case 53: // escape
            if app.isEnabled(.deselect) { app.perform(.deselect) }
            return
        case 49: // space
            if flags.isEmpty {
                if !event.isARepeat {
                    spaceDown = true
                    NSCursor.openHand.set()
                }
                return
            }
        case 123, 124, 125, 126:
            let (dx, dy): (Int, Int) = switch Int(event.keyCode) {
            case 123: (-1, 0)
            case 124: (1, 0)
            case 125: (0, 1)
            default: (0, -1)
            }
            if flags == .option {
                let command: Command = dx < 0 ? .moveLeft : dx > 0 ? .moveRight : dy > 0 ? .moveDown : .moveUp
                app.perform(command)
                if let id = doc.primarySelection { reveal(id) }
                return
            }
            if flags.isEmpty || flags == .shift {
                selectNeighbor(dx: dx, dy: dy, extend: flags == .shift)
                return
            }
        default:
            break
        }
        // Typing with one card selected starts editing its title.
        if flags.subtracting(.shift).isEmpty, doc.selection.count == 1, let chars = event.characters, !chars.isEmpty,
           chars.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }) {
            beginEditing(doc.selection[0], field: .title, replacingWith: chars)
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            spaceDown = false
            if let pointer { updateHover(pointer) } else { NSCursor.arrow.set() }
            return
        }
        super.keyUp(with: event)
    }

    override func resignFirstResponder() -> Bool {
        spaceDown = false
        return super.resignFirstResponder()
    }

    private func selectNeighbor(dx: Int, dy: Int, extend: Bool) {
        guard let doc = document, !doc.cards.isEmpty else { return }
        guard let current = doc.primarySelection.flatMap({ doc.card($0) }) else {
            let first = doc.cards.min { ($0.cell.row, $0.cell.col) < ($1.cell.row, $1.cell.col) }!
            doc.selectOnly(first.id)
            reveal(first.id)
            return
        }
        let candidates = doc.cards.filter { c in
            let d = c.cell - current.cell
            return dx != 0 ? d.col * dx > 0 : d.row * dy > 0
        }
        func score(_ c: Card) -> Int {
            let d = c.cell - current.cell
            let along = dx != 0 ? abs(d.col) : abs(d.row)
            let across = dx != 0 ? abs(d.row) : abs(d.col)
            return along + across * 3
        }
        guard let next = candidates.min(by: { score($0) < score($1) }) else { return }
        if extend {
            var sel = doc.selection.filter { $0 != next.id }
            sel.append(next.id)
            doc.select(sel)
        } else {
            doc.selectOnly(next.id)
        }
        reveal(next.id)
    }

    func reveal(_ id: CardID) {
        guard let cell = document?.card(id)?.cell else { return }
        (enclosingScrollView as? CanvasScrollView)?.reveal(Board.rect(cell).insetBy(dx: -24, dy: -24))
    }

    // MARK: - Editing

    func beginEditing(_ id: CardID, field: CardEditor.Field = .title, replacingWith text: String? = nil) {
        guard let doc = document, let card = doc.card(id) else { return }
        endLabelEditing(commit: true)
        if let editor, editor.cardID == id {
            editor.focus(field)
            return
        }
        endEditing(restoreFocus: false)
        doc.selectOnly(id)
        let ed = CardEditor(card: card, board: self)
        ed.frame = Board.rect(card.cell)
        addSubview(ed)
        editor = ed
        reveal(id)
        ed.focus(field)
        if let text { ed.replaceTitle(with: text) }
        setNeedsDisplay(Board.rect(card.cell).insetBy(dx: -8, dy: -8))
    }

    /// Closes the editor. Its text is already in the document.
    func endEditing(restoreFocus: Bool = true) {
        guard let ed = editor else { return }
        let hadFocus = ed.hasFocus
        editor = nil
        ed.removeFromSuperview()
        document?.breakCoalescing()
        // Text undo inside the editor ends with it; graph undo takes over.
        window?.undoManager?.removeAllActions()
        if restoreFocus && hadFocus { window?.makeFirstResponder(self) }
        needsDisplay = true
    }

    func editorChanged(title: String) {
        guard let ed = editor else { return }
        document?.setTitle(ed.cardID, title)
    }

    func editorChanged(notes: String) {
        guard let ed = editor else { return }
        document?.setBody(ed.cardID, notes)
    }

    /// Called when focus leaves the editor for another view.
    func editorLostFocus() {
        guard let ed = editor, !ed.hasFocus else { return }
        endEditing(restoreFocus: false)
    }

    // MARK: - Link labels

    func beginLabelEditing(_ id: LinkID) {
        guard let doc = document, let route = routes.first(where: { $0.link.id == id }) else { return }
        endEditing(restoreFocus: false)
        endLabelEditing(commit: true)
        doc.selectLink(id)
        let p = LinkRouter.labelPoint(route.points)
        let ed = LinkLabelEditor(linkID: id, text: route.link.label) { [weak self] commit in
            self?.endLabelEditing(commit: commit)
        }
        ed.frame = CGRect(x: p.x - 80, y: p.y - 10, width: 160, height: 20)
        addSubview(ed)
        labelEditor = ed
        window?.makeFirstResponder(ed)
        needsDisplay = true
    }

    func endLabelEditing(commit: Bool) {
        guard let ed = labelEditor else { return }
        labelEditor = nil
        let hadFocus = ed.currentEditor() != nil
        let text = ed.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if commit, let doc = document, let link = doc.link(ed.linkID), link.label != text {
            doc.setLinkLabel(ed.linkID, text)
        }
        ed.removeFromSuperview()
        if hadFocus { window?.makeFirstResponder(self) }
        needsDisplay = true
    }
}

/// A one-line field for a link's label, shown over the link.
final class LinkLabelEditor: NSTextField, NSTextFieldDelegate {
    let linkID: LinkID
    private let finish: (Bool) -> Void
    private var finished = false

    init(linkID: LinkID, text: String, finish: @escaping (Bool) -> Void) {
        self.linkID = linkID
        self.finish = finish
        super.init(frame: .zero)
        stringValue = text
        placeholderString = "Label"
        font = CardLayout.labelFont
        alignment = .center
        isBordered = true
        isBezeled = true
        bezelStyle = .roundedBezel
        focusRingType = .none
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) { done(true); return true }
        if sel == #selector(NSResponder.cancelOperation(_:)) { done(false); return true }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { done(true) }

    private func done(_ commit: Bool) {
        guard !finished else { return }
        finished = true
        DispatchQueue.main.async { [finish] in finish(commit) }
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, enabled: Bool = true, state: Bool = false, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        isEnabled = enabled
        self.state = state ? .on : .off
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}

extension Comparable {
    func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}
