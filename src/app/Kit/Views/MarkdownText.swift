import SwiftUI

/// Renders the Markdown the agent writes: paragraphs, headings, lists and
/// code blocks, with inline emphasis, code and links.
struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    enum Block: Equatable {
        case paragraph(String)
        case heading(String)
        case bullet(String, marker: String)
        case code(String)
    }

    @ViewBuilder private func view(for block: Block) -> some View {
        switch block {
        case .paragraph(let s):
            Text(Self.inline(s))
                .font(Theme.Font.body)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let s):
            Text(Self.inline(s))
                .font(Theme.Font.body.weight(.semibold))
                .foregroundStyle(Theme.text)
                .padding(.top, 2)
        case .bullet(let s, let marker):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                    .font(Theme.Font.body.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .frame(minWidth: 10, alignment: .trailing)
                Text(Self.inline(s))
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let s):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(s)
                    .font(Theme.Font.mono)
                    .foregroundStyle(Theme.text)
                    .padding(7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 3).fill(Theme.field))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.divider, lineWidth: 1))
        }
    }

    static func inline(_ s: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: s, options: options)) ?? AttributedString(s)
    }

    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var code: [String]?

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph.removeAll()
        }

        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let open = code {
                    blocks.append(.code(open.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
                continue
            }
            if code != nil {
                code?.append(line)
                continue
            }
            if trimmed.isEmpty {
                flush()
            } else if let heading = trimmed.firstMatch(of: #/^#{1,6}\s+(.*)$/#) {
                flush()
                blocks.append(.heading(String(heading.1)))
            } else if let bullet = trimmed.firstMatch(of: #/^[-*+]\s+(.*)$/#) {
                flush()
                blocks.append(.bullet(String(bullet.1), marker: "•"))
            } else if let numbered = trimmed.firstMatch(of: #/^(\d+)[.)]\s+(.*)$/#) {
                flush()
                blocks.append(.bullet(String(numbered.2), marker: "\(numbered.1)."))
            } else {
                paragraph.append(line)
            }
        }
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flush()
        return blocks
    }
}
