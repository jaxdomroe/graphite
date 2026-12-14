import AppKit
import SwiftUI

/// The conversation with the graph's agent: transcript, questions it asks,
/// and the composer.
struct AgentPanel: View {
    let app: AppModel
    let doc: DocumentModel

    var body: some View {
        let agent = doc.agent
        VStack(spacing: 0) {
            PanelHeader(title: "Agent") {
                if agent.busy {
                    AgentStateLabel(agent: agent)
                }
                Menu {
                    Button(Command.newSession.title) { app.perform(.newSession) }
                        .disabled(!app.isEnabled(.newSession))
                    Button("Copy Diagnostic Log") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(doc.agentLog, forType: .string)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 20, height: 18)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Agent options")
            }
            Transcript(app: app, doc: doc, agent: agent)
            if let problem = agent.problem {
                ProblemBox(text: problem) { agent.problem = nil }
            }
            if let request = agent.permission {
                PermissionBox(doc: doc, request: request)
            }
            Hairline(color: Theme.divider)
            Composer(app: app, doc: doc)
        }
    }
}

private struct AgentStateLabel: View {
    let agent: AgentModel

    var body: some View {
        HStack(spacing: 5) {
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.7)
                .frame(width: 12, height: 12)
            Text(stateTitle)
                .font(Theme.Font.small)
                .foregroundStyle(Theme.textSecondary)
            if let started = agent.startedAt {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Text(AgentActivity.elapsed(context.date.timeIntervalSince(started)))
                        .font(Theme.Font.small.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
        .padding(.trailing, 4)
    }

    private var stateTitle: String {
        if agent.state == .stopping { return "Stopping" }
        switch agent.mode {
        case .chat: return "Answering"
        case .plan: return "Planning"
        case .map: return "Mapping"
        case .build: return "Building"
        }
    }
}

// MARK: - Transcript

private struct Transcript: View {
    let app: AppModel
    let doc: DocumentModel
    let agent: AgentModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if agent.entries.isEmpty {
                        EmptyTranscript(doc: doc)
                    }
                    ForEach(agent.entries) { entry in
                        EntryView(app: app, doc: doc, entry: entry, live: agent.busy)
                            .id(entry.id)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: agent.entries.count) { _, _ in
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onChange(of: agent.entries.last) { _, _ in
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
        .frame(maxHeight: .infinity)
    }
}

private struct EmptyTranscript: View {
    let doc: DocumentModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(doc.hasFolder ? URL(fileURLWithPath: doc.folder).lastPathComponent : "No working folder")
                .font(Theme.Font.uiMedium)
                .foregroundStyle(Theme.textSecondary)
            Text(AgentOptions.title(AgentOptions.models, doc.agentModel))
                .font(Theme.Font.small)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.vertical, 4)
    }
}

private struct EntryView: View {
    let app: AppModel
    let doc: DocumentModel
    let entry: AgentEntry
    let live: Bool

    var body: some View {
        switch entry.kind {
        case .user:
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.mode.title)
                    .font(Theme.Font.small.weight(.semibold))
                    .foregroundStyle(Theme.textTertiary)
                Text(entry.text.isEmpty ? "Build the graph" : entry.text)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.field))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.divider, lineWidth: 1))
            .padding(.top, 4)
        case .assistant:
            MarkdownText(text: entry.text)
        case .thinking:
            ThinkingView(text: entry.text)
        case .tool:
            ToolRow(entry: entry, live: live)
        case .status:
            StatusRow(app: app, doc: doc, entry: entry)
        case .notice:
            Text(entry.text)
                .font(Theme.Font.ui)
                .foregroundStyle(Theme.textSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .error:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                Text(entry.text)
                    .font(Theme.Font.ui)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.blocked)
        case .result:
            ResultRow(entry: entry)
        }
    }
}

private struct ThinkingView: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .frame(width: 10)
                    Text("Thinking")
                        .font(Theme.Font.ui)
                }
                .foregroundStyle(Theme.textTertiary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                Text(text)
                    .font(Theme.Font.ui)
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 14)
            }
        }
    }
}

private struct ToolRow: View {
    let entry: AgentEntry
    let live: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button {
                if !entry.preview.isEmpty || !entry.detail.isEmpty { expanded.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    icon.frame(width: 12)
                    Text(entry.label.isEmpty ? entry.toolName : entry.label)
                        .font(Theme.Font.uiMedium)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(entry.detail)
                        .font(Theme.Font.mono)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if entry.done, entry.seconds >= 1 {
                        Text(String(format: "%.0fs", entry.seconds))
                            .font(Theme.Font.small.monospacedDigit())
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded, !entry.preview.isEmpty {
                Text(entry.preview)
                    .font(Theme.Font.mono)
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Theme.field))
            }
        }
        .padding(.leading, entry.isChild ? 18 : 0)
    }

    @ViewBuilder private var icon: some View {
        if entry.failed {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.blocked)
        } else if entry.done || !live {
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.textTertiary)
        } else {
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.6)
                .frame(width: 10, height: 10)
        }
    }
}

private struct StatusRow: View {
    let app: AppModel
    let doc: DocumentModel
    let entry: AgentEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: entry.status.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.statusColor(entry.status))
                .frame(width: 12)
            Text(description)
                .font(Theme.Font.ui)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            doc.select(entry.cards)
            if let first = entry.cards.first { app.canvas?.reveal(first) }
        }
    }

    private var description: String {
        let names = entry.cards.compactMap { doc.card($0)?.displayTitle }
        let subject = names.count == 1 ? names[0] : "\(entry.cards.count) cards"
        return "\(subject): \(entry.status.title)" + (entry.text.isEmpty ? "" : " — \(entry.text)")
    }
}

private struct ResultRow: View {
    let entry: AgentEntry

    var body: some View {
        HStack(spacing: 6) {
            Rectangle().fill(Theme.divider).frame(height: 1)
            Text(summary)
                .font(Theme.Font.small.monospacedDigit())
                .foregroundStyle(entry.ok ? Theme.textTertiary : Theme.blocked)
                .fixedSize()
            Rectangle().fill(Theme.divider).frame(height: 1)
        }
        .padding(.vertical, 2)
    }

    private var summary: String {
        var parts: [String] = [entry.ok ? "Finished" : "Stopped"]
        if entry.durationMs > 0 { parts.append(AgentActivity.elapsed(entry.durationMs / 1000)) }
        if entry.cost > 0 { parts.append(String(format: "$%.2f", entry.cost)) }
        let tokens = entry.inputTokens + entry.cachedTokens + entry.outputTokens
        if tokens > 0 { parts.append(tokens >= 1000 ? "\(tokens / 1000)k tokens" : "\(tokens) tokens") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Boxes

private struct ProblemBox: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(Theme.blocked)
            Text(text)
                .font(Theme.Font.ui)
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            IconButton(symbol: "xmark", label: "Dismiss", size: 16, action: dismiss)
        }
        .padding(8)
        .background(Theme.blocked.opacity(0.08))
        .overlay(alignment: .top) { Hairline(color: Theme.divider) }
    }
}

private struct PermissionBox: View {
    let doc: DocumentModel
    let request: PermissionRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Allow \(request.label.isEmpty ? request.tool : request.label)?")
                .font(Theme.Font.header)
                .foregroundStyle(Theme.text)
            if !request.summary.isEmpty {
                Text(request.summary)
                    .font(Theme.Font.ui)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !request.detail.isEmpty {
                ScrollView {
                    Text(request.detail)
                        .font(Theme.Font.mono)
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 3).fill(Theme.field))
            }
            HStack(spacing: 6) {
                Spacer()
                Button("Deny") { doc.answerPermission(allow: false, always: false) }
                if request.canAlways {
                    Button("Always Allow") { doc.answerPermission(allow: true, always: true) }
                }
                Button("Allow") { doc.answerPermission(allow: true, always: false) }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(Theme.accent.opacity(0.07))
        .overlay(alignment: .top) { Hairline(color: Theme.divider) }
    }
}

// MARK: - Composer

private struct Composer: View {
    let app: AppModel
    let doc: DocumentModel
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var doc = doc
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Picker("Mode", selection: $doc.composerMode) {
                    Text("Ask").tag(AgentMode.chat)
                    Text("Plan").tag(AgentMode.plan)
                    Text("Build").tag(AgentMode.build)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 168)
                Spacer(minLength: 0)
                if doc.composerMode == .build && !doc.selection.isEmpty {
                    Text("\(doc.selection.count) selected")
                        .font(Theme.Font.small)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            HStack(alignment: .bottom, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    if doc.composerText.isEmpty {
                        Text(placeholder)
                            .font(Theme.Font.body)
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.leading, 5)
                            .padding(.top, 4)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $doc.composerText)
                        .font(Theme.Font.body)
                        .scrollContentBackground(.hidden)
                        .focused($focused)
                        .onKeyPress(keys: [.return]) { press in
                            if press.modifiers.contains(.shift) || press.modifiers.contains(.option) { return .ignored }
                            send()
                            return .handled
                        }
                }
                .frame(height: 54)
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Theme.field))
                .overlay(RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(focused ? Theme.accent.opacity(0.7) : Theme.fieldBorder, lineWidth: 1))
                sendButton
            }
        }
        .padding(8)
        .onChange(of: app.composerFocusRequest) { _, _ in focused = true }
    }

    @ViewBuilder private var sendButton: some View {
        if doc.agent.busy {
            Button { doc.stopAgent() } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Theme.blocked))
            }
            .buttonStyle(.plain)
            .help(Command.stopAgent.tooltip)
            .accessibilityLabel("Stop")
        } else {
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(canSend ? Theme.accent : Theme.textTertiary))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .help("Send (↩)")
            .accessibilityLabel("Send")
        }
    }

    private var placeholder: String {
        switch doc.composerMode {
        case .chat: "Ask about this graph"
        case .plan: "Describe what to plan"
        case .build, .map: "Instructions for the build"
        }
    }

    private var canSend: Bool {
        if doc.agent.busy { return false }
        // A plan under review can be discussed or revised, but not built.
        if doc.reviewing && doc.composerMode == .build { return false }
        if doc.composerMode == .build { return true }
        return !doc.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }
        let text = doc.composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = doc.composerMode == .build ? doc.selection : []
        doc.composerText = ""
        app.runAgent(doc, doc.composerMode, prompt: text, scope: scope)
    }
}

// MARK: - Review

/// Offers the agent's proposed plan for acceptance.
struct ReviewBar: View {
    let app: AppModel
    let doc: DocumentModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 13))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Proposed plan")
                    .font(Theme.Font.header)
                    .foregroundStyle(Theme.text)
                if !doc.reviewSummary.isEmpty {
                    Text(doc.reviewSummary)
                        .font(Theme.Font.ui)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 12)
            Group {
                Button("Discard") { app.perform(.discardPlan) }
                if doc.reviewReplaces {
                    Button("Add Beside") { app.perform(.addPlanBeside) }
                    Button("Replace Graph") { app.perform(.replaceWithPlan) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Replace Graph") { app.perform(.replaceWithPlan) }
                    Button("Add Beside") { app.perform(.addPlanBeside) }
                        .buttonStyle(.borderedProminent)
                }
            }
            // A revision in progress will replace this proposal.
            .disabled(doc.agent.busy)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Hairline() }
    }
}
