import SwiftUI

/// Every card in build order. Selecting here selects on the canvas.
struct OutlinePanel: View {
    let app: AppModel
    let doc: DocumentModel

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Outline") {
                Text("\(doc.cards.count)")
                    .font(Theme.Font.small)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.trailing, 6)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(ordered) { card in
                            OutlineRow(app: app, doc: doc, card: card, step: doc.step(of: card.id),
                                       selected: doc.isSelected(card.id))
                                .id(card.id)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: doc.primarySelection) { _, id in
                    if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } }
                }
            }
        }
    }

    private var ordered: [Card] {
        let byID = Dictionary(uniqueKeysWithValues: doc.cards.map { ($0.id, $0) })
        var seen = Set<CardID>()
        var out: [Card] = []
        for id in doc.buildOrder {
            if let card = byID[id], seen.insert(id).inserted { out.append(card) }
        }
        for card in doc.cards where !seen.contains(card.id) { out.append(card) }
        return out
    }
}

private struct OutlineRow: View {
    let app: AppModel
    let doc: DocumentModel
    let card: Card
    let step: Int?
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            Text(step.map(String.init) ?? "")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(selected ? Color.white.opacity(0.8) : Theme.textTertiary)
                .frame(width: 20, alignment: .trailing)
            RoundedRectangle(cornerRadius: 1)
                .fill(Theme.color(rgb: card.rgb))
                .frame(width: 3, height: 14)
            Text(card.displayTitle)
                .font(Theme.Font.ui)
                .foregroundStyle(selected ? Color.white : (card.title.isEmpty ? Theme.textTertiary : Theme.text))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if card.status != .todo {
                Image(systemName: card.status.symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(selected ? Color.white : Theme.statusColor(card.status))
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 10)
        .frame(height: 22)
        .background(
            RoundedRectangle(cornerRadius: 3)
                .fill(selected ? Theme.accent : (hovering ? Theme.hover : Color.clear))
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) {
            app.canvas?.reveal(card.id)
            app.canvas?.beginEditing(card.id)
        }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
                doc.toggleSelected(card.id)
            } else {
                doc.selectOnly(card.id)
            }
            app.canvas?.reveal(card.id)
            app.canvas?.focus()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}
