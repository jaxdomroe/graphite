import AppKit

/// Edits a card in place: its title and notes, laid over the card exactly
/// where they are drawn. Every keystroke goes straight to the document.
@MainActor
final class CardEditor: NSView, NSTextViewDelegate {
    enum Field { case title, notes }

    let cardID: CardID
    private weak var board: BoardView?
    let titleView: EditorTextView
    let notesView: EditorTextView
    private let titleScroll: NSScrollView
    private let notesScroll: NSScrollView

    override var isFlipped: Bool { true }

    var titleText: String { titleView.string }
    var notesText: String { notesView.string }

    var hasFocus: Bool {
        guard let responder = window?.firstResponder else { return false }
        return responder === titleView || responder === notesView
    }

    init(card: Card, board: BoardView) {
        cardID = card.id
        self.board = board
        (titleScroll, titleView) = Self.makeTextView(font: CardLayout.titleFont, color: Theme.NS.text)
        (notesScroll, notesView) = Self.makeTextView(font: CardLayout.notesFont, color: Theme.NS.textSecondary)
        super.init(frame: Board.rect(card.cell))
        titleView.string = card.title
        notesView.string = card.body
        for view in [titleView, notesView] {
            view.delegate = self
            view.editor = self
        }
        titleView.setAccessibilityLabel("Card title")
        notesView.setAccessibilityLabel("Card notes")
        addSubview(titleScroll)
        addSubview(notesScroll)
        layoutFields()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private static func makeTextView(font: NSFont, color: NSColor) -> (NSScrollView, EditorTextView) {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none

        let view = EditorTextView(usingTextLayoutManager: false)
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.usesFindBar = false
        view.focusRingType = .none
        view.font = font
        view.textColor = color
        view.typingAttributes = [.font: font, .foregroundColor: color, .paragraphStyle: CardLayout.paragraph]
        view.defaultParagraphStyle = CardLayout.paragraph
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = .zero
        view.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        scroll.documentView = view
        return (scroll, view)
    }

    private func layoutFields() {
        let frames = CardLayout.frames(title: titleView.string)
        titleScroll.frame = frames.title
        notesScroll.frame = frames.notes
        for (scroll, view) in [(titleScroll, titleView), (notesScroll, notesView)] {
            view.frame.size.width = scroll.contentSize.width
            view.textContainer?.containerSize = CGSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        }
    }

    func focus(_ field: Field) {
        let view = field == .title ? titleView : notesView
        window?.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
    }

    /// Typing on a selected card replaces its title, as in a spreadsheet cell.
    func replaceTitle(with text: String) {
        titleView.selectAll(nil)
        titleView.insertText(text, replacementRange: titleView.selectedRange())
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? NSTextView else { return }
        if view === titleView {
            // A title is one paragraph, even when pasted text has line breaks.
            if view.string.contains(where: \.isNewline) {
                let flat = view.string.components(separatedBy: .newlines).joined(separator: " ")
                view.string = flat
            }
            layoutFields()
            board?.editorChanged(title: view.string)
        } else {
            board?.editorChanged(notes: view.string)
        }
        board?.setNeedsDisplay(frame.insetBy(dx: -4, dy: -4))
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            guard textView === titleView else { return false }
            board?.endEditing()
            return true
        case #selector(NSResponder.insertTab(_:)):
            if textView === titleView { focus(.notes) } else { board?.endEditing() }
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            if textView === notesView { focus(.title) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            board?.endEditing()
            return true
        default:
            return false
        }
    }

    func commandReturn() { board?.endEditing() }

    func focusLeft() {
        // Wait until the new first responder is known: moving between title and notes is not leaving.
        DispatchQueue.main.async { [weak self] in self?.board?.editorLostFocus() }
    }
}

/// A text view that reports when focus leaves it and finishes on ⌘↩.
final class EditorTextView: NSTextView {
    weak var editor: CardEditor?

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { editor?.focusLeft() }
        return resigned
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        if flags == .command, event.keyCode == 36 || event.keyCode == 76 {
            editor?.commandReturn()
            return
        }
        super.keyDown(with: event)
    }
}
