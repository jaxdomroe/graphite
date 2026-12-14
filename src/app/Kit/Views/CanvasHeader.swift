import AppKit
import SwiftUI

/// The canvas's own toolbar: card tools on the left, the agent on the right.
struct CanvasHeader: View {
    let app: AppModel
    let doc: DocumentModel

    var body: some View {
        HStack(spacing: 1) {
            ToolButton(app: app, command: .newCard)
            ToolButton(app: app, command: .newConnectedCard)
            ToolButton(app: app, command: .duplicate)
            ToolButton(app: app, command: .delete)
            HeaderDivider()
            ToolButton(app: app, command: .linkSelected)
            ToolButton(app: app, command: .unlinkSelected)
            ToolButton(app: app, command: .reverseLink)
            HeaderDivider()
            ForEach([Command.statusTodo, .statusActive, .statusDone, .statusBlocked]) { c in
                ToolButton(app: app, command: c, tint: c.status.map { $0 == .todo ? Theme.text : Theme.statusColor($0) })
            }
            HeaderDivider()
            CategoryPopup(doc: doc)
            ColorPopup(doc: doc)
            HeaderDivider()
            ToolButton(app: app, command: .tidyUp)
            ToolButton(app: app, command: .tidySelection)
            ToolButton(app: app, command: .compact)
            Spacer(minLength: 8)
            if doc.agent.busy {
                HeaderTextButton(app: app, command: .stopAgent, title: "Stop", tint: Theme.blocked)
            } else {
                HeaderTextButton(app: app, command: .planWithAI, title: "Plan")
                HeaderTextButton(app: app, command: .build, title: doc.selection.isEmpty ? "Build" : "Build All")
                if !doc.selection.isEmpty {
                    HeaderTextButton(app: app, command: .buildSelection, title: "Build Selected")
                }
            }
            HeaderDivider()
            ToolButton(app: app, command: .zoomToFit)
        }
        .padding(.horizontal, 6)
        .frame(height: Theme.panelHeaderHeight)
        .background(Theme.panelHeader)
    }
}

private struct HeaderDivider: View {
    var body: some View {
        Hairline(vertical: true, color: Theme.divider)
            .frame(height: 14)
            .padding(.horizontal, 5)
    }
}

/// An icon and a short label, for the actions that matter most.
private struct HeaderTextButton: View {
    let app: AppModel
    let command: Command
    let title: String
    var tint: Color = Theme.text

    var body: some View {
        Button { app.perform(command) } label: {
            HStack(spacing: 4) {
                Image(systemName: command.symbol)
                    .font(.system(size: 11))
                Text(title)
                    .font(Theme.Font.ui)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .frame(height: 20)
        }
        .buttonStyle(FlatButtonStyle())
        .disabled(!app.isEnabled(command))
        .help(command.tooltip)
    }
}

/// The selection's category, with a menu to change it.
private struct CategoryPopup: View {
    let doc: DocumentModel
    @State private var frame: CGRect = .zero

    var body: some View {
        let cards = doc.selectedCards
        let first = cards.first
        let same = first.map { f in cards.allSatisfy { $0.category == f.category } } ?? false
        Button {
            popUpMenu(CardMenus.category(doc, doc.selectedCards), below: frame)
        } label: {
            HStack(spacing: 5) {
                if let first, same {
                    Swatch(rgb: Category.at(first.category).rgb, size: 8)
                    Text(Category.at(first.category).title)
                } else {
                    Image(systemName: "tag")
                        .font(.system(size: 10))
                    Text(cards.isEmpty ? "Category" : "Mixed")
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .font(Theme.Font.ui)
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 6)
            .frame(height: 20)
        }
        .buttonStyle(FlatButtonStyle())
        .disabled(cards.isEmpty)
        .trackFrame($frame)
        .help("Category")
    }
}

/// The selection's color, with a menu to change it.
private struct ColorPopup: View {
    let doc: DocumentModel
    @State private var frame: CGRect = .zero

    var body: some View {
        let cards = doc.selectedCards
        let first = cards.first
        let same = first.map { f in cards.allSatisfy { $0.rgb == f.rgb } } ?? false
        Button {
            popUpMenu(CardMenus.color(doc, doc.selectedCards), below: frame)
        } label: {
            HStack(spacing: 4) {
                if let first, same {
                    Swatch(rgb: first.rgb, size: 11)
                } else {
                    Image(systemName: "paintpalette")
                        .font(.system(size: 11))
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 6)
            .frame(height: 20)
        }
        .buttonStyle(FlatButtonStyle())
        .disabled(cards.isEmpty)
        .trackFrame($frame)
        .help("Color")
    }
}
