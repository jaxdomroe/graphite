import SwiftUI

/// The whole window: the top bar, then either Home or the workspace.
struct MainView: View {
    let app: AppModel
    let canvas: CanvasController

    var body: some View {
        VStack(spacing: 0) {
            TopBar(app: app)
            Hairline()
            if app.showingHome || app.active == nil {
                HomeView(app: app)
            } else if let doc = app.active {
                Workspace(app: app, doc: doc, canvas: canvas)
                StatusBar(app: app, doc: doc)
            }
        }
        .background(Theme.chrome)
        .overlay(alignment: .top) {
            if app.palette != nil {
                CommandPalette(app: app)
            }
        }
        .frame(minWidth: 960, minHeight: 600)
    }
}

/// Panels around the canvas.
struct Workspace: View {
    let app: AppModel
    let doc: DocumentModel
    let canvas: CanvasController

    var body: some View {
        @Bindable var settings = app.settings
        HStack(spacing: 0) {
            if settings.showOutline {
                OutlinePanel(app: app, doc: doc)
                    .frame(width: settings.outlineWidth)
                    .background(Theme.panel)
                Hairline(vertical: true)
                    .overlay { SplitHandle(axis: .horizontal, value: $settings.outlineWidth, range: 180...420) }
                    .zIndex(1)
            }
            VStack(spacing: 0) {
                if settings.showHeader {
                    CanvasHeader(app: app, doc: doc)
                    Hairline(color: Theme.divider)
                }
                if doc.reviewing { ReviewBar(app: app, doc: doc) }
                CanvasHost(controller: canvas, showLinkLabels: settings.showLinkLabels)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if settings.showProperties || settings.showAgent {
                Hairline(vertical: true)
                    .overlay { SplitHandle(axis: .horizontal, value: $settings.dockWidth, range: 260...560, inverted: true) }
                    .zIndex(1)
                RightDock(app: app, doc: doc)
                    .frame(width: settings.dockWidth)
                    .background(Theme.panel)
            }
        }
    }
}

/// Properties above, agent below, split by a draggable divider.
private struct RightDock: View {
    let app: AppModel
    let doc: DocumentModel

    var body: some View {
        @Bindable var settings = app.settings
        GeometryReader { geo in
            VStack(spacing: 0) {
                if settings.showProperties {
                    PropertiesPanel(app: app, doc: doc)
                        .frame(height: settings.showAgent ? max(120, geo.size.height * settings.propertiesFraction) : nil)
                }
                if settings.showProperties && settings.showAgent {
                    Hairline()
                        .overlay {
                            SplitHandle(axis: .vertical, value: fractionBinding(settings, height: geo.size.height),
                                        range: 120...max(121, geo.size.height - 160))
                        }
                        .zIndex(1)
                }
                if settings.showAgent {
                    AgentPanel(app: app, doc: doc)
                }
            }
        }
    }

    private func fractionBinding(_ settings: AppSettings, height: CGFloat) -> Binding<Double> {
        Binding(
            get: { settings.propertiesFraction * height },
            set: { settings.propertiesFraction = height > 0 ? $0 / height : 0.46 }
        )
    }
}

/// Counts, messages, agent progress and zoom.
struct StatusBar: View {
    let app: AppModel
    let doc: DocumentModel

    var body: some View {
        HStack(spacing: 12) {
            Text(counts)
                .foregroundStyle(Theme.textSecondary)
            if let message = app.statusMessage {
                Text(message)
                    .foregroundStyle(Theme.text)
                    .transition(.opacity)
            }
            Spacer(minLength: 8)
            if doc.agent.busy {
                AgentActivity(agent: doc.agent)
            }
            if !doc.folder.isEmpty {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: doc.folder)])
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                        Text(abbreviated(doc.folder))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: 260, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .help("Show in Finder")
            }
            ZoomControl(app: app)
        }
        .font(Theme.Font.small)
        .padding(.horizontal, 10)
        .frame(height: Theme.statusBarHeight)
        .background(Theme.chrome)
        .overlay(alignment: .top) { Hairline() }
        .animation(.easeOut(duration: 0.15), value: app.statusMessage)
    }

    private var counts: String {
        var parts = ["\(doc.cards.count) \(doc.cards.count == 1 ? "card" : "cards")",
                     "\(doc.links.count) \(doc.links.count == 1 ? "link" : "links")"]
        let done = doc.doneCount
        if done > 0 { parts.append("\(done) done") }
        if doc.selection.count > 1 { parts.append("\(doc.selection.count) selected") }
        return parts.joined(separator: "  ·  ")
    }

    private func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

/// What the agent is doing, with elapsed time.
struct AgentActivity: View {
    let agent: AgentModel

    var body: some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.75)
                .frame(width: 12, height: 12)
            Text(agent.activity.isEmpty ? "Working" : agent.activity)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 260, alignment: .leading)
            if let started = agent.startedAt {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Text(Self.elapsed(context.date.timeIntervalSince(started)))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
        .foregroundStyle(Theme.textSecondary)
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct ZoomControl: View {
    let app: AppModel

    var body: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "minus", label: Command.zoomOut.tooltip, size: 18) { app.perform(.zoomOut) }
            Menu {
                ForEach([50, 75, 100, 150, 200], id: \.self) { percent in
                    Button("\(percent)%") { app.setZoom(CGFloat(percent) / 100) }
                }
                Divider()
                Button(Command.zoomToFit.title) { app.perform(.zoomToFit) }
            } label: {
                Text("\(Int((app.zoomLevel * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 40)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            IconButton(symbol: "plus", label: Command.zoomIn.tooltip, size: 18) { app.perform(.zoomIn) }
        }
    }
}
