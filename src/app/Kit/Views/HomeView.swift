import AppKit
import SwiftUI

/// The Home screen: start something new or reopen any graph.
struct HomeView: View {
    let app: AppModel
    @State private var filter: HomeFilter = .all
    @State private var query = ""

    var body: some View {
        HStack(spacing: 0) {
            HomeSidebar(app: app, filter: $filter)
                .frame(width: 220)
                .background(Theme.panel)
            Hairline(vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    StartSection(app: app)
                    ProjectsSection(app: app, filter: filter, query: $query)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.canvas)
        }
    }
}

enum HomeFilter: String, CaseIterable, Identifiable {
    case all = "All Graphs", files = "Saved", folders = "Folders", unsaved = "Unsaved"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .files: "doc"
        case .folders: "folder"
        case .unsaved: "clock.arrow.circlepath"
        }
    }

    func includes(_ p: Project) -> Bool {
        switch self {
        case .all: true
        case .files: p.kind == .file
        case .folders: p.kind == .folder
        case .unsaved: p.kind == .unsaved
        }
    }
}

private struct HomeSidebar: View {
    let app: AppModel
    @Binding var filter: HomeFilter

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                app.perform(.newGraph)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("New Graph")
                        .font(Theme.Font.uiMedium)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 5).fill(Theme.accent))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Command.newGraph.tooltip)
            .padding(.bottom, 6)

            SidebarRow(title: "Open…", symbol: "folder", selected: false) { app.perform(.open) }
                .help(Command.open.tooltip)
            SidebarRow(title: "Open Folder…", symbol: "folder.badge.gearshape", selected: false) { app.perform(.openFolder) }
                .help(Command.openFolder.tooltip)

            Hairline(color: Theme.divider)
                .padding(.vertical, 10)

            ForEach(HomeFilter.allCases) { f in
                SidebarRow(title: f.rawValue, symbol: f.symbol, selected: filter == f,
                           count: app.library.projects.filter(f.includes).count) { filter = f }
            }

            Spacer(minLength: 0)

            if !app.documents.isEmpty {
                SidebarRow(title: "Back to Graphs", symbol: "arrow.uturn.backward", selected: false) {
                    app.leaveHome()
                }
            }
            SidebarRow(title: "Settings", symbol: "gearshape", selected: false) { app.perform(.settings) }
        }
        .padding(12)
    }
}

private struct SidebarRow: View {
    let title: String
    let symbol: String
    let selected: Bool
    var count: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 11))
                    .frame(width: 16)
                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                Text(title)
                    .font(selected ? Theme.Font.uiMedium : Theme.Font.ui)
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                if let count {
                    Text("\(count)")
                        .font(Theme.Font.small.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatButtonStyle(selected: selected))
    }
}

// MARK: - Start

private struct StartSection: View {
    let app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New")
                .font(Theme.Font.title)
                .foregroundStyle(Theme.text)
            HStack(spacing: 12) {
                StartTile(title: "Blank Graph", symbol: "rectangle.dashed") { app.newGraph() }
                StartTile(title: "Plan with AI", symbol: "list.bullet.rectangle") {
                    app.newGraph(editFirstCard: false)
                    app.focusComposer(.plan)
                }
                StartTile(title: "Map a Folder", symbol: "map") {
                    app.chooseFolder(prompt: "Map") { [weak app] url in
                        guard let app else { return }
                        app.openFolder(url)
                        if let doc = app.active { app.runAgent(doc, .map) }
                    }
                }
            }
        }
    }
}

private struct StartTile: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(hovering ? Theme.accent : Theme.textSecondary)
                    .frame(height: 28)
                Text(title)
                    .font(Theme.Font.uiMedium)
                    .foregroundStyle(Theme.text)
            }
            .frame(width: 138, height: 92)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(hovering ? Theme.accent : Theme.cardBorder, lineWidth: hovering ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Projects

private struct ProjectsSection: View {
    let app: AppModel
    let filter: HomeFilter
    @Binding var query: String

    var body: some View {
        @Bindable var settings = app.settings
        let projects = visible
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(filter == .all ? "Recent" : filter.rawValue)
                    .font(Theme.Font.title)
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 12)
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                    TextField("Filter", text: $query)
                        .textFieldStyle(.plain)
                        .font(Theme.Font.ui)
                }
                .padding(.horizontal, 7)
                .frame(width: 200, height: 22)
                .background(RoundedRectangle(cornerRadius: 4).fill(Theme.field))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.fieldBorder, lineWidth: 1))
                Picker("Layout", selection: $settings.homeLayout) {
                    Image(systemName: "square.grid.2x2").tag(HomeLayout.grid).help("Grid")
                    Image(systemName: "list.bullet").tag(HomeLayout.list).help("List")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            if projects.isEmpty {
                Text(app.library.loading ? "" : (query.isEmpty ? "No graphs yet" : "No graphs match “\(query)”"))
                    .font(Theme.Font.ui)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
            } else if settings.homeLayout == .grid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 280), spacing: 14)],
                          alignment: .leading, spacing: 14) {
                    ForEach(projects) { ProjectTile(app: app, project: $0) }
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(projects) { ProjectRow(app: app, project: $0) }
                }
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.cardBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private var visible: [Project] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return app.library.projects.filter { p in
            filter.includes(p) && (q.isEmpty || p.title.lowercased().contains(q) || p.location.lowercased().contains(q))
        }
    }
}

private struct ProjectTile: View {
    let app: AppModel
    let project: Project
    @State private var hovering = false

    var body: some View {
        Button { app.open(project) } label: {
            VStack(alignment: .leading, spacing: 0) {
                GraphThumbnail(thumb: project.thumb)
                    .frame(height: 128)
                    .background(Theme.canvas)
                Hairline(color: Theme.cardBorder)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: kindSymbol(project.kind))
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textTertiary)
                        Text(project.title)
                            .font(Theme.Font.body.weight(.semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                    }
                    Text(project.location)
                        .font(Theme.Font.small)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Text(details(project))
                        .font(Theme.Font.small)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(hovering ? Theme.accent : Theme.cardBorder, lineWidth: hovering ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu { ProjectMenu(app: app, project: project) }
        .help(project.url.path)
    }
}

private struct ProjectRow: View {
    let app: AppModel
    let project: Project
    @State private var hovering = false

    var body: some View {
        Button { app.open(project) } label: {
            HStack(spacing: 12) {
                GraphThumbnail(thumb: project.thumb)
                    .frame(width: 64, height: 38)
                    .background(Theme.canvas)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.divider, lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.title)
                        .font(Theme.Font.body.weight(.semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(project.location)
                        .font(Theme.Font.small)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 12)
                Text(details(project))
                    .font(Theme.Font.small)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(hovering ? Theme.hover : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu { ProjectMenu(app: app, project: project) }
        .overlay(alignment: .bottom) { Hairline(color: Theme.divider) }
    }
}

private struct ProjectMenu: View {
    let app: AppModel
    let project: Project

    var body: some View {
        Button("Open") { app.open(project) }
        switch project.kind {
        case .file:
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([project.url]) }
            Divider()
            Button("Remove from Home") { app.remove(project) }
        case .folder:
            Button("Show Folder in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.folder)])
            }
            Divider()
            Button("Delete Graph…") { app.remove(project) }
        case .unsaved:
            Divider()
            Button("Delete Graph…") { app.remove(project) }
        }
    }
}

private func kindSymbol(_ kind: Project.Kind) -> String {
    switch kind {
    case .file: "doc"
    case .folder: "folder"
    case .unsaved: "clock.arrow.circlepath"
    }
}

private func details(_ p: Project) -> String {
    var parts = ["\(p.cardCount) \(p.cardCount == 1 ? "card" : "cards")"]
    if p.doneCount > 0 { parts.append("\(p.doneCount) done") }
    parts.append(p.modified.relativeDescription)
    return parts.joined(separator: " · ")
}

/// A miniature of a graph's cards and links.
struct GraphThumbnail: View {
    let thumb: Project.Thumb

    var body: some View {
        Canvas { ctx, size in
            guard let first = thumb.cells.first else { return }
            var lo = first.cell, hi = first.cell
            for c in thumb.cells {
                lo = Cell(min(lo.col, c.cell.col), min(lo.row, c.cell.row))
                hi = Cell(max(hi.col, c.cell.col), max(hi.row, c.cell.row))
            }
            let unit = Board.pitch
            let card = Board.cardSize
            let contentW = CGFloat(hi.col - lo.col + 1) * unit.width - Board.gutter.width
            let contentH = CGFloat(hi.row - lo.row + 1) * unit.height - Board.gutter.height
            let scale = min((size.width - 24) / contentW, (size.height - 20) / contentH, 0.16)
            let ox = (size.width - contentW * scale) / 2
            let oy = (size.height - contentH * scale) / 2
            func rect(_ c: Cell) -> CGRect {
                CGRect(x: ox + CGFloat(c.col - lo.col) * unit.width * scale,
                       y: oy + CGFloat(c.row - lo.row) * unit.height * scale,
                       width: card.width * scale, height: card.height * scale)
            }
            var lines = Path()
            for link in thumb.links {
                let a = rect(link.from), b = rect(link.to)
                let start = CGPoint(x: a.maxX, y: a.midY), end = CGPoint(x: b.minX, y: b.midY)
                let mid = (start.x + end.x) / 2
                lines.move(to: start)
                if abs(start.y - end.y) < 0.5 || end.x <= start.x {
                    lines.addLine(to: end)
                } else {
                    lines.addLine(to: CGPoint(x: mid, y: start.y))
                    lines.addLine(to: CGPoint(x: mid, y: end.y))
                    lines.addLine(to: end)
                }
            }
            ctx.stroke(lines, with: .color(Color(nsColor: Theme.NS.link)), lineWidth: 0.75)
            let radius = max(1, Board.cornerRadius * scale)
            for c in thumb.cells {
                let r = rect(c.cell)
                let shape = Path(roundedRect: r, cornerRadius: radius)
                ctx.fill(shape, with: .color(Theme.card))
                ctx.stroke(shape, with: .color(Theme.cardBorder), lineWidth: 0.5)
                ctx.fill(Path(CGRect(x: r.minX, y: r.minY + 0.5, width: max(1.5, 3 * scale * 2), height: r.height - 1)),
                         with: .color(Theme.color(rgb: c.rgb)))
                let bar = CGRect(x: r.minX + r.width * 0.12, y: r.minY + r.height * 0.32,
                                 width: r.width * 0.6, height: max(1, r.height * 0.1))
                ctx.fill(Path(roundedRect: bar, cornerRadius: bar.height / 2),
                         with: .color(Theme.textTertiary.opacity(0.6)))
                if c.status == .done {
                    ctx.fill(Path(CGRect(x: r.minX, y: r.maxY - max(1, r.height * 0.06), width: r.width,
                                         height: max(1, r.height * 0.06))), with: .color(Theme.done))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
