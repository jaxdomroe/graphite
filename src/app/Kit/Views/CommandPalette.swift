import SwiftUI

/// Runs any command or jumps to any card by name.
struct CommandPalette: View {
    let app: AppModel
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private enum Item: Identifiable {
        case command(Command)
        case card(Card, step: Int?)

        var id: String {
            switch self {
            case .command(let c): "c-" + c.rawValue
            case .card(let card, _): "k-\(card.id)"
            }
        }
    }

    var body: some View {
        let items = results
        ZStack(alignment: .top) {
            Color.black.opacity(0.001)
                .onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: app.palette == .cards ? "rectangle.and.text.magnifyingglass" : "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textTertiary)
                    TextField(app.palette == .cards ? "Find a card" : "Search commands and cards", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($focused)
                        .onSubmit { run(items) }
                        .onKeyPress(.upArrow) {
                            highlighted = max(0, highlighted - 1)
                            return .handled
                        }
                        .onKeyPress(.downArrow) {
                            highlighted = min(max(0, items.count - 1), highlighted + 1)
                            return .handled
                        }
                        .onKeyPress(.escape) {
                            close()
                            return .handled
                        }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                if !items.isEmpty {
                    Hairline(color: Theme.divider)
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                    row(item, highlighted: index == highlighted)
                                        .id(index)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            highlighted = index
                                            run(items)
                                        }
                                }
                            }
                            .padding(4)
                        }
                        .frame(height: min(340, CGFloat(items.count) * 28 + 8))
                        .onChange(of: highlighted) { _, i in proxy.scrollTo(i) }
                    }
                }
            }
            .frame(width: 560)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.fieldBorder, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
            .padding(.top, 64)
        }
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in highlighted = 0 }
    }

    @ViewBuilder private func row(_ item: Item, highlighted: Bool) -> some View {
        HStack(spacing: 10) {
            switch item {
            case .command(let c):
                Image(systemName: c.symbol)
                    .font(.system(size: 12))
                    .frame(width: 18)
                    .foregroundStyle(highlighted ? .white : Theme.textSecondary)
                Text(c.title.replacingOccurrences(of: "…", with: ""))
                    .font(Theme.Font.body)
                    .foregroundStyle(highlighted ? .white : Theme.text)
                Text(c.info.group.rawValue)
                    .font(Theme.Font.small)
                    .foregroundStyle(highlighted ? Color.white.opacity(0.75) : Theme.textTertiary)
                Spacer(minLength: 8)
                if let s = c.info.shortcut {
                    Text(s.display)
                        .font(Theme.Font.ui)
                        .foregroundStyle(highlighted ? Color.white.opacity(0.85) : Theme.textTertiary)
                }
            case .card(let card, let step):
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.color(rgb: card.rgb))
                    .frame(width: 4, height: 16)
                    .frame(width: 18)
                Text(card.displayTitle)
                    .font(Theme.Font.body)
                    .foregroundStyle(highlighted ? .white : Theme.text)
                    .lineLimit(1)
                Text(Category.at(card.category).title)
                    .font(Theme.Font.small)
                    .foregroundStyle(highlighted ? Color.white.opacity(0.75) : Theme.textTertiary)
                Spacer(minLength: 8)
                if let step {
                    Text("Step \(step)")
                        .font(Theme.Font.ui.monospacedDigit())
                        .foregroundStyle(highlighted ? Color.white.opacity(0.85) : Theme.textTertiary)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 4).fill(highlighted ? Theme.accent : Color.clear))
    }

    private var results: [Item] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        var items: [Item] = []
        if app.palette != .cards {
            let commands = Command.allCases.filter { c in
                c != .commandPalette && app.isEnabled(c) && matches(words, "\(c.title) \(c.info.keywords) \(c.info.group.rawValue)")
            }
            let ranked = words.isEmpty ? commands : commands.sorted { a, b in
                rank(a.title, words) < rank(b.title, words)
            }
            items += ranked.map { .command($0) }
        }
        if let doc = app.active, app.palette == .cards || !words.isEmpty {
            let cards = doc.cards.filter { matches(words, "\($0.title) \($0.body) \(Category.at($0.category).title)") }
                .sorted { (doc.step(of: $0.id) ?? .max) < (doc.step(of: $1.id) ?? .max) }
            items += cards.prefix(50).map { .card($0, step: doc.step(of: $0.id)) }
        }
        return items
    }

    private func matches(_ words: [String], _ text: String) -> Bool {
        let haystack = text.lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }

    /// Lower is better: titles that start with the query come first.
    private func rank(_ title: String, _ words: [String]) -> Int {
        let t = title.lowercased()
        guard let first = words.first else { return 0 }
        if t.hasPrefix(first) { return 0 }
        if t.split(separator: " ").contains(where: { $0.hasPrefix(first) }) { return 1 }
        return 2
    }

    private func run(_ items: [Item]) {
        guard items.indices.contains(highlighted) else { return }
        let item = items[highlighted]
        close()
        switch item {
        case .command(let c):
            app.perform(c)
        case .card(let card, _):
            app.active?.selectOnly(card.id)
            app.canvas?.reveal(card.id)
        }
    }

    private func close() {
        app.palette = nil
        app.canvas?.focus()
    }
}
