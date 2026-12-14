import Foundation
import GraphiteCore
import Observation

public enum AgentMode: UInt8, CaseIterable, Sendable {
    case chat = 0, plan, map, build

    public var title: String {
        switch self {
        case .chat: "Ask"
        case .plan: "Plan"
        case .map: "Map"
        case .build: "Build"
        }
    }
}

public enum AgentState: UInt8, Sendable {
    case idle = 0, starting, running, stopping
}

public struct AgentEntry: Identifiable, Equatable, Sendable {
    public enum Kind: UInt8, Sendable { case user = 0, assistant, thinking, tool, status, notice, error, result }

    public let id: Int
    public let kind: Kind
    public let mode: AgentMode
    public let text: String
    public let toolName: String
    public let label: String
    public let detail: String
    public let preview: String
    public let isChild: Bool
    public let done: Bool
    public let failed: Bool
    public let seconds: Double
    public let cards: [CardID]
    public let status: CardStatus
    public let ok: Bool
    public let cost: Double
    public let inputTokens: Int
    public let cachedTokens: Int
    public let outputTokens: Int
    public let turns: Int
    public let durationMs: Double

    init(index: Int, _ e: GREntry) {
        id = index
        kind = Kind(rawValue: e.kind) ?? .notice
        mode = AgentMode(rawValue: e.mode) ?? .chat
        text = String(cString: e.text)
        toolName = String(cString: e.toolName)
        label = String(cString: e.label)
        detail = String(cString: e.detail)
        preview = String(cString: e.preview)
        isChild = e.parent.pointee != 0
        done = e.done
        failed = e.failed
        seconds = Double(e.seconds)
        cards = e.cardCount > 0 && e.cards != nil ? Array(UnsafeBufferPointer(start: e.cards, count: e.cardCount)) : []
        status = CardStatus(rawValue: e.status) ?? .todo
        ok = e.ok
        cost = e.cost
        inputTokens = Int(e.inputTokens)
        cachedTokens = Int(e.cachedTokens)
        outputTokens = Int(e.outputTokens)
        turns = Int(e.turns)
        durationMs = e.durationMs
    }
}

public struct PermissionRequest: Equatable, Sendable {
    public let id: String
    public let tool: String
    public let label: String
    public let summary: String
    public let detail: String
    public let canAlways: Bool
}

/// The agent conversation of one document, mirrored from the core.
@Observable
public final class AgentModel {
    public private(set) var entries: [AgentEntry] = []
    public private(set) var state: AgentState = .idle
    public private(set) var mode: AgentMode = .chat
    public private(set) var activity = ""
    public private(set) var permission: PermissionRequest?
    public private(set) var totalCost = 0.0
    public private(set) var startedAt: Date?
    /// Set when the agent could not start (for example, no Node.js).
    public var problem: String?

    @ObservationIgnored private var revision: UInt64 = .max
    @ObservationIgnored private var lastState: AgentState = .idle

    public var busy: Bool { state != .idle }

    func sync(_ handle: OpaquePointer) {
        let rev = gr_agent_revision(handle)
        let st = AgentState(rawValue: gr_agent_state(handle)) ?? .idle
        if st != lastState {
            if lastState == .idle { startedAt = Date() }
            if st == .idle { startedAt = nil }
            lastState = st
        }
        if state != st { state = st }
        guard rev != revision else { return }
        revision = rev
        mode = AgentMode(rawValue: gr_agent_mode(handle)) ?? .chat
        activity = String(cString: gr_agent_activity(handle))
        totalCost = gr_agent_total_cost(handle)
        let count = gr_agent_entry_count(handle)
        var next: [AgentEntry] = []
        next.reserveCapacity(count)
        for i in 0..<count { next.append(AgentEntry(index: i, gr_agent_entry(handle, i))) }
        if next != entries { entries = next }
        var p = GRPermission()
        if gr_agent_permission(handle, &p) {
            let req = PermissionRequest(id: String(cString: p.id), tool: String(cString: p.tool),
                                        label: String(cString: p.label), summary: String(cString: p.summary),
                                        detail: String(cString: p.detail), canAlways: p.canAlways)
            if permission != req { permission = req }
        } else if permission != nil {
            permission = nil
        }
    }
}

/// Agent choices offered in the app.
public enum AgentOptions {
    public static let models: [(id: String, title: String)] = [
        ("claude-opus-5-5", "Opus 5.5"),
        ("claude-sonnet-5-5", "Sonnet 5.5"),
        ("claude-haiku-5-5", "Haiku 5.5"),
        ("claude-fable-5-2", "Fable 5.2"),
    ]
    public static let efforts: [(id: String, title: String)] = [
        ("", "Automatic"), ("low", "Low"), ("medium", "Medium"), ("high", "High"), ("xhigh", "Extra High"), ("max", "Max"),
    ]
    public static let permissions: [(id: String, title: String)] = [
        ("default", "Ask First"), ("acceptEdits", "Auto-Edit"), ("bypassPermissions", "Full Access"),
    ]

    public static func title(_ list: [(id: String, title: String)], _ id: String) -> String {
        list.first { $0.id == id }?.title ?? (id.isEmpty ? list.first?.title ?? "" : id)
    }
}
