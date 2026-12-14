import AppKit
import SwiftUI

/// The scroll view around the board: panning, pinch and ⌘-scroll zoom.
@MainActor
public final class CanvasScrollView: NSScrollView {
    var onLayout: (() -> Void)?

    override public func tile() {
        super.tile()
        onLayout?()
    }

    /// Scrolls just enough to show `rect`, animated.
    func reveal(_ rect: CGRect) {
        let clip = contentView
        let visible = clip.bounds
        guard !visible.contains(rect) else { return }
        var origin = visible.origin
        if rect.width > visible.width || rect.minX < visible.minX { origin.x = rect.minX }
        else if rect.maxX > visible.maxX { origin.x = rect.maxX - visible.width }
        if rect.height > visible.height || rect.minY < visible.minY { origin.y = rect.minY }
        else if rect.maxY > visible.maxY { origin.y = rect.maxY - visible.height }
        let target = clip.constrainBoundsRect(CGRect(origin: origin, size: visible.size)).origin
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.allowsImplicitAnimation = true
            clip.animator().setBoundsOrigin(target)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reflectScrolledClipView(self.contentView)
            }
        }
    }
}

/// Owns the board and its scroll view for the life of the window, and
/// gives the rest of the app a small interface to them.
@MainActor
public final class CanvasController: NSObject, CanvasControlling {
    public let scrollView = CanvasScrollView()
    let board = BoardView(frame: CGRect(origin: .zero, size: Board.size(through: Cell(0, 0))))
    private weak var app: AppModel?
    private var pendingRestore = false
    /// A card whose editor opens once the canvas is in the window.
    private var pendingEdit: CardID?
    private var heldKeys: [NSEvent] = []

    public init(app: AppModel) {
        self.app = app
        super.init()
        board.app = app
        scrollView.documentView = board
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Theme.NS.canvas
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.25
        scrollView.maxMagnification = 2
        scrollView.usesPredominantAxisScrolling = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.onLayout = { [weak self] in self?.layoutChanged() }
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    @objc private func boundsChanged() {
        board.updateSize()
        if app?.zoomLevel != scrollView.magnification { app?.zoomLevel = scrollView.magnification }
    }

    private func layoutChanged() {
        board.updateSize()
        if pendingRestore, scrollView.contentView.bounds.width > 0 {
            pendingRestore = false
            restoreViewState()
        }
        if let id = pendingEdit, isReady {
            pendingEdit = nil
            board.beginEditing(id)
            releaseHeldKeys()
        }
    }

    // MARK: - CanvasControlling

    public func show(_ doc: DocumentModel?) {
        guard board.document !== doc else { return }
        saveViewState()
        board.setDocument(doc)
        pendingRestore = true
        if scrollView.window != nil, scrollView.contentView.bounds.width > 0 {
            pendingRestore = false
            restoreViewState()
        }
    }

    public func saveViewState() {
        guard let doc = board.document else { return }
        let origin = scrollView.contentView.bounds.origin
        doc.setView(x: origin.x, y: origin.y, zoom: scrollView.magnification)
    }

    private func restoreViewState() {
        guard let doc = board.document else { return }
        let view = doc.view
        let zoom = view.zoom > 0 ? CGFloat(view.zoom) : 1
        scrollView.magnification = zoom.clamped(scrollView.minMagnification, scrollView.maxMagnification)
        board.updateSize()
        scroll(to: CGPoint(x: view.x, y: view.y))
        app?.zoomLevel = scrollView.magnification
    }

    private func scroll(to origin: CGPoint) {
        let clip = scrollView.contentView
        clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: origin, size: clip.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    private var visibleCenter: CGPoint {
        let b = scrollView.contentView.bounds
        return CGPoint(x: b.midX, y: b.midY)
    }

    public func zoom(by factor: CGFloat) {
        let m = (scrollView.magnification * factor).clamped(scrollView.minMagnification, scrollView.maxMagnification)
        scrollView.setMagnification(m, centeredAt: visibleCenter)
    }

    public func actualSize() { scrollView.setMagnification(1, centeredAt: visibleCenter) }

    public func zoomToFit() {
        guard let doc = board.document, let extent = doc.extent else { return }
        fit(Board.rect(extent.min).union(Board.rect(extent.max)), maxZoom: 1)
    }

    public func zoomToSelection() {
        guard let doc = board.document else { return }
        let rects = doc.selectedCards.map { Board.rect($0.cell) }
        guard let first = rects.first else { return }
        fit(rects.dropFirst().reduce(first) { $0.union($1) }, maxZoom: 1.5)
    }

    /// Zooms so `rect` fills the view (never past `maxZoom`) and centers it.
    private func fit(_ rect: CGRect, maxZoom: CGFloat) {
        let padded = rect.insetBy(dx: -Board.margin, dy: -Board.margin)
        let viewport = scrollView.contentView.frame.size
        guard viewport.width > 0, viewport.height > 0 else { return }
        let m = min(viewport.width / padded.width, viewport.height / padded.height)
            .clamped(scrollView.minMagnification, maxZoom)
        scrollView.magnification = m
        board.updateSize()
        let visible = scrollView.contentView.bounds.size
        scroll(to: CGPoint(x: padded.midX - visible.width / 2, y: padded.midY - visible.height / 2))
    }

    public func reveal(_ id: CardID) { board.reveal(id) }

    public func beginEditing(_ id: CardID) {
        if isReady {
            board.beginEditing(id)
            return
        }
        // A graph that was just opened is not in the window yet. The editor
        // opens at the next layout, and keys typed until then wait for it.
        pendingEdit = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.pendingEdit == id else { return }
            self.pendingEdit = nil
            self.releaseHeldKeys()
        }
    }

    /// Keeps a key typed while an editor is about to open, so it lands in the
    /// editor instead of being lost. Returns false when no editor is pending.
    func holdKey(_ event: NSEvent) -> Bool {
        guard pendingEdit != nil else { return false }
        heldKeys.append(event)
        return true
    }

    private func releaseHeldKeys() {
        let keys = heldKeys
        heldKeys.removeAll()
        for key in keys { (board.window ?? NSApp.keyWindow)?.sendEvent(key) }
    }

    private var isReady: Bool { board.window != nil && scrollView.contentView.bounds.width > 0 }

    public func endEditing() {
        board.endEditing(restoreFocus: false)
        board.endLabelEditing(commit: true)
    }

    public func focus() { board.window?.makeFirstResponder(board) }

    public var editingCard: CardID? { board.editor?.cardID }
    public var pointerCell: Cell? { board.pointerCell }
    public var visibleCenterCell: Cell { Board.cell(at: visibleCenter) }
    public var zoomLevel: CGFloat { scrollView.magnification }
}

/// Puts the long-lived canvas into the SwiftUI layout.
struct CanvasHost: NSViewRepresentable {
    let controller: CanvasController
    let showLinkLabels: Bool

    func makeNSView(context: Context) -> CanvasScrollView { controller.scrollView }

    func updateNSView(_ view: CanvasScrollView, context: Context) {
        controller.board.showLinkLabels = showLinkLabels
    }
}
