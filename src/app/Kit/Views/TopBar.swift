import AppKit
import SwiftUI

/// The bar across the top of the window: Home, the menus, one tab per open
/// graph, and search.
struct TopBar: View {
    let app: AppModel

    var body: some View {
        ZStack {
            WindowDragArea()
            HStack(spacing: 0) {
                Color.clear.frame(width: app.fullScreen ? 8 : 74)
                homeButton
                BarDivider()
                HStack(spacing: 0) {
                    ForEach(AppDelegate.windowMenuTitles, id: \.self) { MenuTitle(app: app, title: $0) }
                }
                .fixedSize()
                BarDivider()
                GraphTabs(app: app)
                    .frame(maxWidth: .infinity, alignment: .leading)
                searchField
                    .padding(.leading, 8)
                    .padding(.trailing, 8)
            }
        }
        .frame(height: app.topBarHeight)
        .background(Theme.chrome)
    }

    private var homeButton: some View {
        Button {
            app.perform(.home)
        } label: {
            Image(systemName: app.showingHome ? "house.fill" : "house")
                .font(.system(size: 12))
                .foregroundStyle(app.showingHome ? Theme.accent : Theme.text)
                .frame(width: 28, height: 22)
        }
        .buttonStyle(FlatButtonStyle(selected: app.showingHome))
        .help(Command.home.tooltip)
        .accessibilityLabel("Home")
    }

    private var searchField: some View {
        Button {
            app.perform(.commandPalette)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .medium))
                Text("Search")
                    .font(Theme.Font.ui)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 7)
            .frame(width: 180, height: 20)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.field.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.fieldBorder.opacity(0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(Command.commandPalette.tooltip)
        .accessibilityLabel("Search commands and cards")
    }
}

private struct BarDivider: View {
    var body: some View {
        Hairline(vertical: true, color: Theme.separator)
            .frame(height: 16)
            .padding(.horizontal, 6)
    }
}

/// A menu title that opens its menu under itself.
private struct MenuTitle: View {
    let app: AppModel
    let title: String
    @State private var frame: CGRect = .zero

    var body: some View {
        Button {
            if let menu = app.menuProvider?(title) { popUpMenu(menu, below: frame) }
        } label: {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 8)
                .frame(height: 22)
        }
        .buttonStyle(FlatButtonStyle())
        .trackFrame($frame)
        .accessibilityLabel("\(title) menu")
    }
}

/// One tab per open graph.
private struct GraphTabs: View {
    let app: AppModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(app.documents.enumerated()), id: \.element.id) { index, doc in
                GraphTab(app: app, doc: doc, active: !app.showingHome && index == app.activeIndex)
            }
            IconButton(symbol: "plus", label: Command.newGraph.tooltip, size: 22) { app.perform(.newGraph) }
        }
    }
}

private struct GraphTab: View {
    let app: AppModel
    let doc: DocumentModel
    let active: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            if doc.agent.busy {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.6)
                    .frame(width: 12, height: 12)
            } else {
                Image(systemName: doc.hasFolder ? "folder" : "square.grid.3x2")
                    .font(.system(size: 9.5))
                    .foregroundStyle(active ? Theme.accent : Theme.textTertiary)
                    .frame(width: 12)
            }
            Text(doc.displayTitle)
                .font(active ? Theme.Font.uiMedium : Theme.Font.ui)
                .foregroundStyle(active ? Theme.text : Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            closeButton
        }
        .padding(.leading, 8)
        .padding(.trailing, 3)
        .frame(minWidth: 70, idealWidth: 160, maxWidth: 180)
        .frame(height: 22)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(active ? Theme.raised : (hovering ? Theme.hover : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(active ? Theme.divider : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { app.activate(doc) }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Close") { app.close(doc) }
            if doc.hasFolder {
                Button("Show Folder in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: doc.folder)])
                }
            }
        }
        .help(doc.fileURL?.path ?? (doc.hasFolder ? doc.folder : doc.displayTitle))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(doc.displayTitle)
    }

    @ViewBuilder private var closeButton: some View {
        let unsaved = doc.dirty && doc.fileURL != nil
        Button { app.close(doc) } label: {
            ZStack {
                if unsaved && !hovering {
                    Circle().fill(Theme.textSecondary).frame(width: 6, height: 6)
                } else {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(width: 16, height: 16)
        }
        .buttonStyle(FlatButtonStyle(radius: 3))
        .opacity(active || hovering || unsaved ? 1 : 0)
        .accessibilityLabel("Close \(doc.displayTitle)")
    }
}
