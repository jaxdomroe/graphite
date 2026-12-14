import AppKit

/// Where text sits inside a card. Drawing and the inline editor both use
/// these numbers, so a card's text does not move when editing starts.
enum CardLayout {
    static let inset: CGFloat = 12
    static let stripeWidth: CGFloat = 3
    static let headerTop: CGFloat = 9
    static let headerHeight: CGFloat = 13
    static let titleTop: CGFloat = 27
    static let notesGap: CGFloat = 3
    static let bottomInset: CGFloat = 9
    static let titleLines = 2

    static let headerFont = NSFont.systemFont(ofSize: 10, weight: .medium)
    static let stepFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let notesFont = NSFont.systemFont(ofSize: 11)
    static let labelFont = NSFont.systemFont(ofSize: 10)

    static let titleLineHeight: CGFloat = ceil(NSLayoutManager().defaultLineHeight(for: titleFont))
    static let notesLineHeight: CGFloat = ceil(NSLayoutManager().defaultLineHeight(for: notesFont))

    static var textWidth: CGFloat { Board.cardSize.width - inset * 2 }

    static let paragraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byWordWrapping
        return p
    }()

    static func titleAttributes(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: titleFont, .foregroundColor: color, .paragraphStyle: paragraph]
    }

    static func notesAttributes(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: notesFont, .foregroundColor: color, .paragraphStyle: paragraph]
    }

    /// The title block's height for this text: one or two lines.
    static func titleHeight(_ text: String) -> CGFloat {
        let sample = text.isEmpty ? "M" : text
        let bounds = NSAttributedString(string: sample, attributes: titleAttributes(.black))
            .boundingRect(with: CGSize(width: textWidth, height: 10_000), options: [.usesLineFragmentOrigin])
        let lines = max(1, min(titleLines, Int((ceil(bounds.height) / titleLineHeight).rounded())))
        return titleLineHeight * CGFloat(lines)
    }

    /// Title and notes frames relative to the card's top-left corner.
    static func frames(title: String) -> (title: CGRect, notes: CGRect) {
        let titleRect = CGRect(x: inset, y: titleTop, width: textWidth, height: titleHeight(title))
        let notesTop = titleRect.maxY + notesGap
        let notesRect = CGRect(x: inset, y: notesTop, width: textWidth,
                               height: max(0, Board.cardSize.height - notesTop - bottomInset))
        return (titleRect, notesRect)
    }
}
