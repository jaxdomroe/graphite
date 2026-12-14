import AppKit
import SwiftUI

/// Details of the selection: one card, several cards, a link, or the graph
/// itself when nothing is selected.
struct PropertiesPanel: View {
    let app: AppModel
    let doc: DocumentModel

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Properties")
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    content
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var content: some View {
        let cards = doc.selectedCards
        if cards.count == 1, let card = cards.first {
            CardProperties(app: app, doc: doc, card: card)
        } else if cards.count > 1 {
            MultiCardProperties(app: app, doc: doc, cards: cards)
        } else if let id = doc.selectedLink, let link = doc.link(id) {
            LinkProperties(app: app, doc: doc, link: link)
        } else {
            GraphProperties(app: app, doc: doc)
        }
    }
}

// MARK: - One card

private struct CardProperties: View {
    let app: AppModel
    let doc: DocumentModel
    let card: Card

    var body: some View {
        FormRow(label: "Title") {
            PanelTextField(placeholder: "Untitled", text: Binding(
                get: { card.title },
                set: { doc.setTitle(card.id, $0.replacingOccurrences(of: "\n", with: " ")) }
            ))
        }
        FormRow(label: "Notes", alignment: .top) {
            NotesEditor(text: Binding(get: { card.body }, set: { doc.setBody(card.id, $0) }))
                .frame(height: 96)
        }
        FormRow(label: "Category", alignment: .center) {
            PopupField(title: card.categoryLocked ? Category.at(card.category).title
                       : "Automatic (\(Category.at(card.category).title))",
                       swatch: Category.at(card.category).rgb) {
                CardMenus.category(doc, [card])
            }
        }
        FormRow(label: "Color", alignment: .center) {
            SwatchRow(doc: doc, cards: [card])
        }
        FormRow(label: "Status", alignment: .center) {
            PopupField(title: card.status.title, symbol: card.status.symbol,
                       symbolColor: Theme.statusColor(card.status)) {
                CardMenus.status(doc, [card])
            }
        }
        if !card.statusNote.isEmpty {
            FormRow(label: "") {
                Text(card.statusNote)
                    .font(Theme.Font.ui)
                    .foregroundStyle(card.status == .blocked ? Theme.blocked : Theme.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if let step = doc.step(of: card.id) {
            FormRow(label: "Step") {
                Text("\(step) of \(doc.cards.count)")
                    .font(Theme.Font.ui)
                    .foregroundStyle(Theme.text)
            }
        }
        LinkList(app: app, doc: doc, title: "Depends On", links: doc.incoming(card.id), other: \.from)
        LinkList(app: app, doc: doc, title: "Leads To", links: doc.outgoing(card.id), other: \.to)
    }
}

/// The links of a card, each a way to jump to the card at its other end.
private struct LinkList: View {
    let app: AppModel
    let doc: DocumentModel
    let title: String
    let links: [Link]
    let other: KeyPath<Link, CardID>

    var body: some View {
        if !links.isEmpty {
            SectionTitle(text: title)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(links) { link in
                    if let card = doc.card(link[keyPath: other]) {
                        Button {
                            doc.selectOnly(card.id)
                            app.canvas?.reveal(card.id)
                        } label: {
                            HStack(spacing: 6) {
                                Swatch(rgb: card.rgb, size: 8)
                                Text(card.displayTitle)
                                    .font(Theme.Font.ui)
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                if !link.label.isEmpty {
                                    Text(link.label)
                                        .font(Theme.Font.small)
                                        .foregroundStyle(Theme.textTertiary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if card.status != .todo {
                                    Image(systemName: card.status.symbol)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(Theme.statusColor(card.status))
                                }
                            }
                            .padding(.horizontal, 6)
                            .frame(height: 20)
                        }
                        .buttonStyle(FlatButtonStyle())
                    }
                }
            }
        }
    }
}

// MARK: - Several cards

private struct MultiCardProperties: View {
    let app: AppModel
    let doc: DocumentModel
    let cards: [Card]

    var body: some View {
        Text("\(cards.count) cards selected")
            .font(Theme.Font.header)
            .foregroundStyle(Theme.text)
        FormRow(label: "Category", alignment: .center) {
            let first = cards[0]
            let same = cards.allSatisfy { $0.category == first.category }
            PopupField(title: same ? Category.at(first.category).title : "Mixed",
                       swatch: same ? Category.at(first.category).rgb : nil) {
                CardMenus.category(doc, cards)
            }
        }
        FormRow(label: "Color", alignment: .center) {
            SwatchRow(doc: doc, cards: cards)
        }
        FormRow(label: "Status", alignment: .center) {
            let first = cards[0]
            let same = cards.allSatisfy { $0.status == first.status }
            PopupField(title: same ? first.status.title : "Mixed", symbol: same ? first.status.symbol : nil,
                       symbolColor: Theme.statusColor(first.status)) {
                CardMenus.status(doc, cards)
            }
        }
        HStack(spacing: 6) {
            ActionButton(title: "Link", command: .linkSelected, app: app)
            ActionButton(title: "Unlink", command: .unlinkSelected, app: app)
            ActionButton(title: "Tidy", command: .tidySelection, app: app)
        }
        .padding(.leading, 66)
    }
}

// MARK: - A link

private struct LinkProperties: View {
    let app: AppModel
    let doc: DocumentModel
    let link: Link

    var body: some View {
        Text("Link")
            .font(Theme.Font.header)
            .foregroundStyle(Theme.text)
        FormRow(label: "From", alignment: .center) { cardButton(link.from) }
        FormRow(label: "To", alignment: .center) { cardButton(link.to) }
        FormRow(label: "Label") {
            PanelTextField(placeholder: "None", text: Binding(
                get: { link.label },
                set: { doc.setLinkLabel(link.id, $0) }
            ))
        }
        HStack(spacing: 6) {
            ActionButton(title: "Reverse", command: .reverseLink, app: app)
            Button("Delete") { doc.deleteLink(link.id) }
                .controlSize(.small)
        }
        .padding(.leading, 66)
    }

    @ViewBuilder private func cardButton(_ id: CardID) -> some View {
        if let card = doc.card(id) {
            Button {
                doc.selectOnly(id)
                app.canvas?.reveal(id)
            } label: {
                HStack(spacing: 6) {
                    Swatch(rgb: card.rgb, size: 8)
                    Text(card.displayTitle)
                        .font(Theme.Font.ui)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .frame(height: 20)
            }
            .buttonStyle(FlatButtonStyle())
        }
    }
}

// MARK: - The graph

private struct GraphProperties: View {
    let app: AppModel
    let doc: DocumentModel

    var body: some View {
        FormRow(label: "Name") {
            PanelTextField(placeholder: doc.displayTitle, text: Binding(
                get: { doc.title },
                set: { doc.setTitle($0) }
            ))
        }
        FormRow(label: "Folder", alignment: .center) {
            HStack(spacing: 6) {
                Text(doc.folder.isEmpty ? "None" : URL(fileURLWithPath: doc.folder).lastPathComponent)
                    .font(Theme.Font.ui)
                    .foregroundStyle(doc.folder.isEmpty ? Theme.textTertiary : Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(doc.folder)
                Spacer(minLength: 0)
                Button(doc.folder.isEmpty ? "Choose…" : "Change…") { app.perform(.chooseFolder) }
                    .controlSize(.small)
            }
        }
        if let url = doc.fileURL {
            FormRow(label: "File") {
                Text(url.lastPathComponent)
                    .font(Theme.Font.ui)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(url.path)
            }
        }
        FormRow(label: "Cards") {
            Text("\(doc.cards.count) cards, \(doc.links.count) links, \(doc.doneCount) done")
                .font(Theme.Font.ui)
                .foregroundStyle(Theme.text)
        }
        SectionTitle(text: "Agent")
        AgentPickers(doc: doc, labelWidth: 58)
            .padding(.leading, 0)
    }
}

// MARK: - Pieces

/// A small push button bound to a command.
private struct ActionButton: View {
    let title: String
    let command: Command
    let app: AppModel

    var body: some View {
        Button(title) { app.perform(command) }
            .controlSize(.small)
            .disabled(!app.isEnabled(command))
    }
}

/// Swatches for a card's own color, with the category color first.
private struct SwatchRow: View {
    let doc: DocumentModel
    let cards: [Card]

    var body: some View {
        let ids = cards.map(\.id)
        let current: UInt32?? = cards.allSatisfy({ $0.customColor == cards[0].customColor }) ? .some(cards[0].customColor) : .none
        HStack(spacing: 3) {
            chip(selected: current == .some(nil), help: "Category Color") {
                doc.setColor(ids, nil)
            } content: {
                ZStack {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.color(rgb: Category.at(cards[0].category).rgb))
                    Path { p in
                        p.move(to: CGPoint(x: 1, y: 11))
                        p.addLine(to: CGPoint(x: 11, y: 1))
                    }
                    .stroke(Theme.field, lineWidth: 1.5)
                }
            }
            ForEach(Array(Theme.swatches.enumerated()), id: \.offset) { index, rgb in
                chip(selected: current == .some(rgb), help: Theme.swatchNames[index]) {
                    doc.setColor(ids, rgb)
                } content: {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.color(rgb: rgb))
                }
            }
        }
    }

    private func chip(selected: Bool, help: String, action: @escaping () -> Void,
                      @ViewBuilder content: () -> some View) -> some View {
        Button(action: action) {
            content()
                .frame(width: 12, height: 12)
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A pop-up field that opens an AppKit menu, so menu items can carry colors.
struct PopupField: View {
    let title: String
    var swatch: UInt32?
    var symbol: String?
    var symbolColor: Color = Theme.text
    let menu: () -> NSMenu
    @State private var frame: CGRect = .zero

    var body: some View {
        Button {
            popUpMenu(menu(), below: frame)
        } label: {
            HStack(spacing: 6) {
                if let swatch { Swatch(rgb: swatch, size: 9) }
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(symbolColor)
                }
                Text(title)
                    .font(Theme.Font.ui)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 3).fill(Theme.field))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.fieldBorder, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .trackFrame($frame)
        .accessibilityLabel(title)
    }
}

/// A plain text editor styled like the panel's fields.
struct NotesEditor: View {
    @Binding var text: String

    var body: some View {
        TextEditor(text: $text)
            .font(Theme.Font.body)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 2)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 3).fill(Theme.field))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.fieldBorder, lineWidth: 1))
    }
}

extension View {
    /// Keeps `frame` set to this view's frame in window coordinates.
    func trackFrame(_ frame: Binding<CGRect>) -> some View {
        background(GeometryReader { geo in
            Color.clear
                .onAppear { frame.wrappedValue = geo.frame(in: .global) }
                .onChange(of: geo.frame(in: .global)) { _, new in frame.wrappedValue = new }
        })
    }
}

/// Opens `menu` just below a view whose window frame is `frame`.
@MainActor
func popUpMenu(_ menu: NSMenu, below frame: CGRect) {
    guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let content = window.contentView else { return }
    let point = NSPoint(x: frame.minX, y: content.bounds.height - frame.maxY - 2)
    menu.popUp(positioning: nil, at: window.convertPoint(toScreen: point), in: nil)
}

/// Model, effort and access for the graph's agent.
struct AgentPickers: View {
    let doc: DocumentModel
    var labelWidth: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            picker("Model", AgentOptions.models, doc.agentModel) { doc.setAgent(model: $0) }
            picker("Effort", AgentOptions.efforts, doc.agentEffort) { doc.setAgent(effort: $0) }
            picker("Access", AgentOptions.permissions, doc.agentPermission) { doc.setAgent(permission: $0) }
        }
    }

    private func picker(_ label: String, _ options: [(id: String, title: String)], _ value: String,
                        _ set: @escaping (String) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(Theme.Font.label)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: labelWidth, alignment: .trailing)
            Picker(label, selection: Binding(get: { value }, set: set)) {
                ForEach(options, id: \.id) { Text($0.title).tag($0.id) }
                if !options.contains(where: { $0.id == value }) {
                    Text(value).tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
