import Foundation
import GraphiteCore
import Observation

/// One open graph. Owns the core document and mirrors what the views need
/// from it; every edit goes through the core, which keeps the undo history.
@Observable
public final class DocumentModel: Identifiable {
    public let id = UUID()
    @ObservationIgnored let handle: OpaquePointer

    // Mirrored state
    public private(set) var cards: [Card] = []
    public private(set) var links: [Link] = []
    public private(set) var buildOrder: [CardID] = []
    public private(set) var title = ""
    public private(set) var folder = ""
    public private(set) var dirty = false
    public private(set) var reviewing = false
    public private(set) var reviewSummary = ""
    public private(set) var reviewRequest = ""
    public private(set) var reviewReplaces = true
    public private(set) var undoTitle: String?
    public private(set) var redoTitle: String?
    public private(set) var agentModel = ""
    public private(set) var agentEffort = ""
    public private(set) var agentPermission = ""
    /// Increases whenever the mirrored state changes.
    public private(set) var version = 0

    @ObservationIgnored private var cardIndex: [CardID: Int] = [:]
    @ObservationIgnored private var stepIndex: [CardID: Int] = [:]
    @ObservationIgnored private var coreRevision: UInt64 = 0

    /// Where the person saved the graph, if they did.
    public var fileURL: URL?
    /// The app-managed file for graphs that belong to a folder or were never saved.
    public var storeURL: URL?

    // Selection: cards in the order they were picked, or one link.
    public private(set) var selection: [CardID] = []
    public private(set) var selectedLink: LinkID?

    public let agent = AgentModel()
    /// The agent composer's draft and mode, kept per graph.
    public var composerMode: AgentMode = .chat
    public var composerText = ""
    @ObservationIgnored var onAgentEvents: ((DocumentModel, GRAgentEvents) -> Void)?
    @ObservationIgnored private var observers: [UUID: () -> Void] = [:]
    @ObservationIgnored private var wakeBox: Unmanaged<WakeBox>?

    init(handle: OpaquePointer) {
        self.handle = handle
        sync(force: true)
        let box = Unmanaged.passRetained(WakeBox(self))
        wakeBox = box
        gr_agent_set_wake(handle, { context in
            guard let context else { return }
            // Runs on an agent reader thread: hold the box until the main queue polls.
            let box = Unmanaged<WakeBox>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { box.document?.pollAgent() }
        }, box.toOpaque())
    }

    public convenience init(title: String = "") {
        self.init(handle: gr_document_new(title))
    }

    /// Reads a .graphite file.
    public static func open(_ url: URL) throws -> DocumentModel {
        var error: UnsafeMutablePointer<CChar>?
        guard let h = gr_document_open(url.path, &error) else {
            throw GraphiteError(takeString(error))
        }
        return DocumentModel(handle: h)
    }

    deinit {
        // Clearing the wake waits for any callback in progress, so the box can go.
        gr_agent_set_wake(handle, nil, nil)
        gr_document_free(handle)
        wakeBox?.release()
    }

    // MARK: - Identity

    /// The name shown in tabs and the window title.
    public var displayTitle: String {
        if !title.isEmpty { return title }
        if let fileURL { return fileURL.deletingPathExtension().lastPathComponent }
        if !folder.isEmpty { return URL(fileURLWithPath: folder).lastPathComponent }
        return "Untitled"
    }

    public var hasFolder: Bool { !folder.isEmpty }
    public var isBlank: Bool { gr_document_is_blank(handle) }

    // MARK: - Observation for AppKit views

    @discardableResult
    func observe(_ fn: @escaping () -> Void) -> UUID {
        let key = UUID()
        observers[key] = fn
        return key
    }

    func stopObserving(_ key: UUID) { observers[key] = nil }

    private func notify() {
        version += 1
        for fn in observers.values { fn() }
    }

    // MARK: - Mirroring

    func sync(force: Bool = false) {
        let rev = gr_document_revision(handle)
        guard force || rev != coreRevision else { return }
        coreRevision = rev

        let count = gr_card_count(handle)
        var next: [Card] = []
        next.reserveCapacity(count)
        for i in 0..<count { next.append(Card(gr_card_at(handle, i))) }
        cards = next
        cardIndex = Dictionary(uniqueKeysWithValues: next.enumerated().map { ($1.id, $0) })

        let linkCount = gr_edge_count(handle)
        var nextLinks: [Link] = []
        nextLinks.reserveCapacity(linkCount)
        for i in 0..<linkCount { nextLinks.append(Link(gr_edge_at(handle, i))) }
        links = nextLinks

        var order = [UInt32](repeating: 0, count: count)
        let n = order.withUnsafeMutableBufferPointer { gr_build_order(handle, $0.baseAddress, $0.count) }
        buildOrder = Array(order.prefix(min(n, count)))
        stepIndex = Dictionary(uniqueKeysWithValues: buildOrder.enumerated().map { ($1, $0 + 1) })

        title = String(cString: gr_document_title(handle))
        folder = String(cString: gr_document_folder(handle))
        dirty = gr_document_dirty(handle)
        reviewing = gr_reviewing(handle)
        reviewSummary = String(cString: gr_review_summary(handle))
        reviewRequest = String(cString: gr_review_request(handle))
        reviewReplaces = gr_review_replaces(handle)
        undoTitle = gr_can_undo(handle) ? String(cString: gr_undo_label(handle)) : nil
        redoTitle = gr_can_redo(handle) ? String(cString: gr_redo_label(handle)) : nil
        agentModel = String(cString: gr_document_agent_model(handle))
        agentEffort = String(cString: gr_document_agent_effort(handle))
        agentPermission = String(cString: gr_document_agent_permission(handle))

        pruneSelection()
        agent.sync(handle)
        notify()
    }

    // MARK: - Queries

    public func card(_ id: CardID) -> Card? { cardIndex[id].map { cards[$0] } }
    public func link(_ id: LinkID) -> Link? { links.first { $0.id == id } }
    public func cardAt(_ cell: Cell) -> Card? { cards.first { $0.cell == cell } }
    /// The card's position in the build order, counting from 1.
    public func step(of id: CardID) -> Int? { stepIndex[id] }
    public func incoming(_ id: CardID) -> [Link] { links.filter { $0.to == id } }
    public func outgoing(_ id: CardID) -> [Link] { links.filter { $0.from == id } }
    public var doneCount: Int { cards.filter { $0.status == .done }.count }

    public var extent: (min: Cell, max: Cell)? {
        guard let first = cards.first else { return nil }
        var lo = first.cell, hi = first.cell
        for c in cards {
            lo = Cell(Swift.min(lo.col, c.cell.col), Swift.min(lo.row, c.cell.row))
            hi = Cell(Swift.max(hi.col, c.cell.col), Swift.max(hi.row, c.cell.row))
        }
        return (lo, hi)
    }

    // MARK: - Selection

    public var primarySelection: CardID? { selection.last }
    public var selectedCards: [Card] { selection.compactMap(card) }
    public func isSelected(_ id: CardID) -> Bool { selection.contains(id) }

    public func select(_ ids: [CardID]) {
        let next = ids.filter { cardIndex[$0] != nil }
        guard next != selection || selectedLink != nil else { return }
        selection = next
        selectedLink = nil
        notify()
    }

    public func selectOnly(_ id: CardID?) { select(id.map { [$0] } ?? []) }

    public func toggleSelected(_ id: CardID) {
        if let i = selection.firstIndex(of: id) {
            var next = selection
            next.remove(at: i)
            select(next)
        } else {
            select(selection + [id])
        }
    }

    public func selectLink(_ id: LinkID?) {
        guard selectedLink != id || !selection.isEmpty else { return }
        selection = []
        selectedLink = id
        notify()
    }

    public func selectAll() { select(cards.map(\.id)) }
    public func clearSelection() {
        guard !selection.isEmpty || selectedLink != nil else { return }
        selection = []
        selectedLink = nil
        notify()
    }

    private func pruneSelection() {
        selection.removeAll { cardIndex[$0] == nil }
        if let l = selectedLink, !links.contains(where: { $0.id == l }) { selectedLink = nil }
    }

    // MARK: - Editing

    private func change(_ fn: () -> Void) {
        fn()
        sync()
    }

    @discardableResult
    public func addCard(near cell: Cell, title: String = "") -> CardID {
        var id: CardID = 0
        change { id = gr_add_card(handle, cell.c, title) }
        selectOnly(id)
        return id
    }

    @discardableResult
    public func addConnectedCard(from: CardID) -> CardID? {
        var id: CardID = 0
        change { id = gr_add_connected_card(handle, from) }
        guard id != 0 else { return nil }
        selectOnly(id)
        return id
    }

    public func setTitle(_ id: CardID, _ text: String) { change { gr_set_card_title(handle, id, text) } }
    public func setBody(_ id: CardID, _ text: String) { change { gr_set_card_body(handle, id, text) } }

    public func setCategory(_ ids: [CardID], _ category: Category?) {
        change {
            ids.withIDs { p, n in
                if let category { gr_set_category(handle, p, n, UInt8(category.index)) }
                else { gr_set_auto_category(handle, p, n) }
            }
        }
    }

    public func setColor(_ ids: [CardID], _ rgb: UInt32?) {
        change { ids.withIDs { gr_set_color(handle, $0, $1, rgb != nil, rgb ?? 0) } }
    }

    public func setStatus(_ ids: [CardID], _ status: CardStatus) {
        change { ids.withIDs { gr_set_status(handle, $0, $1, status.rawValue) } }
    }

    @discardableResult
    public func move(_ ids: [CardID], by delta: Cell, coalesce: String = "") -> Bool {
        var moved = false
        change { moved = ids.withIDs { gr_move_cards(handle, $0, $1, delta.c, coalesce) } }
        return moved
    }

    public func delete(_ ids: [CardID]) { change { ids.withIDs { gr_delete_cards(handle, $0, $1) } } }

    @discardableResult
    public func connect(_ from: CardID, _ to: CardID) -> Bool {
        var made = false
        change { made = gr_connect(handle, from, to) }
        return made
    }

    @discardableResult
    public func linkChain(_ ids: [CardID]) -> Int {
        var made: Int32 = 0
        change { made = ids.withIDs { gr_link_chain(handle, $0, $1) } }
        return Int(made)
    }

    @discardableResult
    public func unlinkAmong(_ ids: [CardID]) -> Int {
        var removed: Int32 = 0
        change { removed = ids.withIDs { gr_unlink_among(handle, $0, $1) } }
        return Int(removed)
    }

    public func deleteLink(_ id: LinkID) { change { gr_delete_edge(handle, id) } }
    public func reverseLink(_ id: LinkID) { change { gr_reverse_edge(handle, id) } }
    public func setLinkLabel(_ id: LinkID, _ label: String) { change { gr_set_edge_label(handle, id, label) } }

    public func copy(_ ids: [CardID]) -> String { ids.withIDs { takeString(gr_copy(handle, $0, $1)) } }

    @discardableResult
    public func paste(_ text: String, at cell: Cell?) -> [CardID] {
        var out = [UInt32](repeating: 0, count: 4096)
        var n = 0
        change {
            n = out.withUnsafeMutableBufferPointer { buf in
                if let cell {
                    var c = cell.c
                    return gr_paste(handle, text, &c, buf.baseAddress, buf.count)
                }
                return gr_paste(handle, text, nil, buf.baseAddress, buf.count)
            }
        }
        let ids = Array(out.prefix(min(n, out.count)))
        if !ids.isEmpty { select(ids) }
        return ids
    }

    @discardableResult
    public func duplicate(_ ids: [CardID]) -> [CardID] {
        var out = [UInt32](repeating: 0, count: max(ids.count, 1))
        var n = 0
        change {
            n = ids.withIDs { p, count in
                out.withUnsafeMutableBufferPointer { gr_duplicate(handle, p, count, $0.baseAddress, $0.count) }
            }
        }
        let created = Array(out.prefix(min(n, out.count)))
        if !created.isEmpty { select(created) }
        return created
    }

    public func tidy(_ ids: [CardID] = []) { change { ids.withIDs { gr_tidy(handle, $0, $1) } } }
    public func compact() { change { gr_compact(handle) } }
    public func insertColumn(at col: Int) { change { gr_insert_column(handle, Int32(col)) } }
    public func insertRow(at row: Int) { change { gr_insert_row(handle, Int32(row)) } }
    public func resetProgress() { change { gr_reset_statuses(handle) } }
    public func breakCoalescing() { gr_break_coalescing(handle) }

    public func undo() { change { _ = gr_undo(handle) } }
    public func redo() { change { _ = gr_redo(handle) } }

    // MARK: - Document properties

    public func setTitle(_ text: String) { change { gr_document_set_title(handle, text) } }

    public func attachFolder(_ path: String) { change { gr_document_attach_folder(handle, path) } }

    public func setAgent(model: String? = nil, effort: String? = nil, permission: String? = nil) {
        change {
            gr_document_set_agent(handle, model ?? agentModel, effort ?? agentEffort, permission ?? agentPermission)
        }
    }

    public var view: (x: Double, y: Double, zoom: Double) {
        var x: Float = 0, y: Float = 0, z: Float = 1
        gr_document_view(handle, &x, &y, &z)
        return (Double(x), Double(y), Double(z))
    }

    public func setView(x: Double, y: Double, zoom: Double) {
        gr_document_set_view(handle, Float(x), Float(y), Float(zoom))
    }

    public func markDirty() {
        gr_document_set_dirty(handle, true)
        sync(force: true)
    }

    public func exportMarkdown() -> String { takeString(gr_document_export_markdown(handle, displayTitle)) }

    // MARK: - Files

    public func write(to url: URL) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard gr_document_save(handle, url.path, &error) else { throw GraphiteError(takeString(error)) }
        sync(force: true)
    }

    // MARK: - Review

    @discardableResult
    public func acceptProposal(replace: Bool) -> [CardID] {
        var out = [UInt32](repeating: 0, count: 4096)
        var n = 0
        change { n = out.withUnsafeMutableBufferPointer { gr_accept_proposal(handle, replace, $0.baseAddress, $0.count) } }
        let added = Array(out.prefix(min(n, out.count)))
        select(added)
        return added
    }

    public func declineProposal() { change { gr_decline_proposal(handle) } }

    // MARK: - Agent

    func runAgent(_ mode: AgentMode, prompt: String, scope: [CardID], launch: AgentLaunch) throws {
        var error: UnsafeMutablePointer<CChar>?
        let ok = launch.nodePath.withCString { node in
            launch.resourceDir.withCString { res in
                launch.scratchDir.withCString { scratch in
                    var l = GRAgentLaunch(nodePath: node, resourceDir: res, scratchDir: scratch,
                                          showThinking: launch.showThinking)
                    return scope.withIDs { gr_agent_run(handle, mode.rawValue, prompt, $0, $1, displayTitle, &l, &error) }
                }
            }
        }
        sync(force: true)
        if !ok { throw GraphiteError(takeString(error)) }
        agent.problem = nil
    }

    func pollAgent() {
        let events = gr_agent_poll(handle)
        sync(force: events.changed)
        agent.sync(handle)
        onAgentEvents?(self, events)
    }

    public func stopAgent() { gr_agent_stop(handle); pollAgent() }
    public func answerPermission(allow: Bool, always: Bool) { gr_agent_answer(handle, allow, always); pollAgent() }
    public func newAgentSession() { change { gr_agent_new_session(handle) } }
    public var agentLog: String { takeString(gr_agent_log(handle)) }
}

struct AgentLaunch {
    var nodePath = ""
    var resourceDir = ""
    var scratchDir = ""
    var showThinking = true
}

public struct GraphiteError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Lets agent threads reach a document without keeping it alive.
final class WakeBox {
    weak var document: DocumentModel?
    init(_ document: DocumentModel) { self.document = document }
}
