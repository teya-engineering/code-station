import AppKit
import SwiftUI
import StationCore

// A source pane: one text view, with line numbers beside it
// and syntax colour on whatever is on screen.
//
// SwiftUI can do either half of that but not both at once. A Text draws colour and can sit
// next to a gutter but cannot be typed into; a TextEditor can be typed into but draws
// neither. AppKit provides both in one pane.
struct CodeEditorView: NSViewRepresentable {
    // Which file is in the pane. A change swaps the document outright: new text, scrolled
    // back to the top, nothing treated as something the user typed.
    let documentID: String
    @Binding var text: String
    let language: CodeLanguage?
    let matches: [NSRange]
    let currentMatch: Int?
    var findQuery = ""
    // A 1-based line to scroll to and select. Applied once for each new value or file.
    var revealLine: Int?
    var isEditable = true
    var textScale: CGFloat = 1
    var onFind: (() -> Void)?
    // The blame column beside the line numbers. Nil shuts it.
    var blame: BlameColumnModel?
    var blameActions = BlameColumnActions()
    var blameJump: BlameJump?
    // A right-click on the line numbers, with where it landed in the window.
    var onGutterMenu: ((CGPoint) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> CodeEditorPane {
        context.coordinator.makePane()
    }

    func updateNSView(_ pane: CodeEditorPane, context: Context) {
        context.coordinator.reduceMotion = context.environment.accessibilityReduceMotion
        context.coordinator.apply(self)
    }

    static func dismantleNSView(_ pane: CodeEditorPane, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate {
        private var parent: CodeEditorView
        private weak var textView: CodeDocumentView?
        private weak var gutter: LineNumberGutter?
        private weak var pane: CodeEditorPane?
        var reduceMotion = false
        private var blameShown = false
        private var blameLandings = 0
        private var jumped: BlameJump?

        private var documentID: String?
        private var language: CodeLanguage?
        private var lineIndex = LineIndex("")
        private var matches: [NSRange] = []
        private var currentMatch: Int?
        // Which match the pane has already been scrolled to. Following the match's range
        // instead would drag the pane back to it on every keystroke before it, since
        // typing above a match moves it.
        private var revealed: Int?
        private var revealedQuery = ""
        private var revealedLine: Int?

        // The state each line starts in, read as far down the file as the highlighter has
        // got. An edit drops everything from that line on, so the tail is read again only
        // when it is scrolled back into view.
        private var states: [CodeHighlight.State] = [.normal]

        // Where the earliest change since the last pass landed. The caret is not enough:
        // a paste or an undo moves it to the end of what changed.
        private var changedFrom: Int?
        // The text the view holds. Comparing the pane's text with this copy is instant
        // while they are the same string, where reading it back from the view after
        // every keystroke walks the whole file.
        private var shown = ""

        // Colouring writes attributes, which comes back round as another change to react
        // to. One pass at a time keeps that from feeding itself.
        private var colouring = false

        // Whether a viewport pass is already waiting to run. However many notifications
        // arrive before it does, they all want the same thing, so one pass covers them.
        private var colourQueued = false

        init(_ parent: CodeEditorView) {
            self.parent = parent
        }

        // The whole pane, built here rather than in makeNSView so it can be stood up
        // without a SwiftUI context behind it.
        func makePane() -> CodeEditorPane {
            // The text system is built by hand so the view starts on TextKit 1: the gutter
            // walks the layout manager, and asking a TextKit 2 view for one mid-life
            // throws its layout away.
            let storage = NSTextStorage()
            storage.delegate = self
            let layoutManager = NSLayoutManager()
            // The scroll view needs the complete document height before it can expose the
            // full vertical range. Syntax colouring remains limited to the viewport.
            layoutManager.allowsNonContiguousLayout = false
            storage.addLayoutManager(layoutManager)
            let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                         height: CGFloat.greatestFiniteMagnitude))
            container.widthTracksTextView = false
            container.lineFragmentPadding = 0
            layoutManager.addTextContainer(container)

            let textView = CodeDocumentView(frame: .zero, textContainer: container)
            textView.delegate = self
            textView.isEditable = parent.isEditable
            textView.isRichText = false
            textView.importsGraphics = false
            textView.allowsUndo = parent.isEditable
            textView.drawsBackground = false
            textView.insertionPointColor = NSColor(Theme.accent)
            textView.textContainerInset = CodeEditorStyle.inset
            textView.typingAttributes = CodeEditorStyle.attributes(scale: parent.textScale)
            textView.turnOffProseHelpers()
            // Height follows the text on its own. Width does not: a non-wrapping view
            // would have to lay the whole file out to find its widest line, so it is
            // measured instead and set from there.
            textView.isVerticallyResizable = true
            textView.isHorizontallyResizable = false
            textView.minSize = .zero
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                      height: CGFloat.greatestFiniteMagnitude)
            textView.autoresizingMask = []

            let scrollView = NSScrollView()
            scrollView.documentView = textView
            scrollView.drawsBackground = false
            scrollView.borderType = .noBorder
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.scrollerStyle = .overlay
            scrollView.horizontalScrollElasticity = .none

            let gutter = LineNumberGutter(textView: textView)
            textView.textContainerInset.width = gutter.thickness + CodeEditorStyle.inset.width
            let pane = CodeEditorPane(scrollView: scrollView, gutter: gutter)

            self.textView = textView
            self.gutter = gutter
            self.pane = pane

            // The gutter and the colouring both follow the viewport, so both are redone
            // whenever the pane scrolls under the text or changes size around it. Without
            // the second, a pane that is laid out after its text arrives never colours
            // more than the sliver it was first measured at.
            let clip = scrollView.contentView
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(viewportMoved), name: name, object: clip)
            }
            return pane
        }

        // MARK: - From SwiftUI

        func apply(_ parent: CodeEditorView) {
            let scaleChanged = self.parent.textScale != parent.textScale
            self.parent = parent
            guard let textView else { return }
            textView.isEditable = parent.isEditable
            textView.onFind = parent.onFind
            textView.onGutterMenu = parent.onGutterMenu
            let swapped = documentID != parent.documentID

            if documentID != parent.documentID {
                documentID = parent.documentID
                language = parent.language
                load(parent.text, into: textView)
                textView.scrollToTop()
            } else if shown != parent.text || scaleChanged {
                // The pane's own text moved under the view, which means a revert. The same
                // file is still open, so it is left where the reader had it.
                load(parent.text, into: textView)
            } else if language != parent.language {
                language = parent.language
                states = [.normal]
            }

            matches = parent.matches
            currentMatch = parent.currentMatch
            if currentMatch != revealed || parent.findQuery != revealedQuery {
                revealed = currentMatch
                revealedQuery = parent.findQuery
                if let index = currentMatch, matches.indices.contains(index) {
                    textView.scrollRangeToVisible(matches[index])
                }
            }
            if parent.revealLine != revealedLine {
                revealedLine = parent.revealLine
                if let line = parent.revealLine { reveal(line: line, in: textView) }
            }
            applyBlame(swapped: swapped, in: textView)
            colourViewport()
        }

        // The column slides open when it is switched on in a file that is already in
        // front. A file that arrives with its blame on simply has it.
        private func applyBlame(swapped: Bool, in textView: CodeDocumentView) {
            guard let pane else { return }
            let column = pane.blameColumn
            column.actions = parent.blameActions
            column.reduceMotion = reduceMotion
            let shown = parent.blame != nil
            let opened = shown && !blameShown && !swapped
            if shown != blameShown {
                blameShown = shown
                column.isOn = shown
                pane.setBlameShown(shown, animated: !swapped && !reduceMotion)
            }
            if let model = parent.blame {
                let landed = (model.landings != blameLandings || opened) && !swapped && !model.runs.isEmpty
                blameLandings = model.landings
                column.show(model, landing: landed)
            }
            guard parent.blameJump != jumped else { return }
            jumped = parent.blameJump
            if let jump = jumped, !swapped { self.jump(to: jump.lines, in: textView) }
        }

        // Scrolls the lines into sight without touching the caret, and marks them.
        private func jump(to lines: Range<Int>, in textView: CodeDocumentView) {
            guard let span = textView.span(ofLines: lines, in: lineIndex),
                  let scrollView = textView.enclosingScrollView else { return }
            let clip = scrollView.contentView
            let lowest = max(0, textView.frame.height - clip.bounds.height)
            let origin = NSPoint(x: clip.bounds.minX, y: min(max(0, span.lowerBound - BlameMetrics.jumpRoom), lowest))
            if reduceMotion {
                clip.scroll(to: origin)
                scrollView.reflectScrolledClipView(clip)
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = Motion.controlDuration
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    clip.animator().setBoundsOrigin(origin)
                } completionHandler: {
                    MainActor.assumeIsolated { scrollView.reflectScrolledClipView(clip) }
                }
            }
            pane?.blameColumn.mark(lines)
        }

        private func reveal(line: Int, in textView: CodeDocumentView) {
            let index = min(max(line - 1, 0), lineIndex.count - 1)
            let start = lineIndex.start(of: index)
            let end = index + 1 < lineIndex.count
                ? lineIndex.start(of: index + 1)
                : (textView.string as NSString).length
            let range = NSRange(location: start, length: max(0, end - start))
            textView.setSelectedRange(range)
            // A pane that has just been built has no size until SwiftUI lays it out, and
            // scrolling before then goes nowhere. The line is centred so the code above
            // it, which is usually what explains it, is on screen too.
            DispatchQueue.main.async { [weak textView] in
                guard let textView,
                      let layoutManager = textView.layoutManager,
                      let container = textView.textContainer,
                      let clip = textView.enclosingScrollView?.contentView else { return }
                let glyphs = layoutManager.glyphRange(forCharacterRange: range,
                                                      actualCharacterRange: nil)
                let lineRect = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
                let top = lineRect.midY + textView.textContainerOrigin.y - clip.bounds.height / 2
                let maxTop = max(0, textView.frame.height - clip.bounds.height)
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(0, top), maxTop)))
                textView.enclosingScrollView?.reflectScrolledClipView(clip)
            }
        }

        private func load(_ text: String, into textView: CodeDocumentView) {
            textView.string = text
            shown = text
            textView.typingAttributes = CodeEditorStyle.attributes(scale: parent.textScale)
            // The one place the type and the spacing are set. Everything typed afterwards
            // arrives carrying them, so colouring never has to put them back.
            textView.textStorage?.setAttributes(
                CodeEditorStyle.attributes(scale: parent.textScale),
                range: NSRange(location: 0, length: (text as NSString).length))
            if let container = textView.textContainer {
                textView.layoutManager?.ensureLayout(for: container)
            }
            textView.undoManager?.removeAllActions()
            textView.setContentWidth(MonoMetrics.width(ofLongestIn: text) * parent.textScale)
            reindex(text)
            states = [.normal]
            changedFrom = nil
            revealed = nil
            revealedLine = nil
        }

        private func reindex(_ text: String) {
            lineIndex = LineIndex(text as NSString)
            gutter?.index = lineIndex
            pane?.blameColumn.index = lineIndex
        }

        // MARK: - Typing

        func textStorage(_ storage: NSTextStorage, didProcessEditing edited: NSTextStorageEditActions,
                         range: NSRange, changeInLength delta: Int) {
            guard edited.contains(.editedCharacters) else { return }
            changedFrom = min(changedFrom ?? range.location, range.location)
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            let text = textView.string
            shown = text
            reindex(text)

            let line = lineIndex.line(at: changedFrom ?? 0)
            changedFrom = nil
            // The start of the line the change landed on is the last thing the highlighter
            // can still be sure of, so everything after it goes.
            states = Array(states.prefix(line + 1))

            // The pane only ever gets wider while a file is open. Shrinking it back would
            // mean measuring every line again on every keystroke to find the new longest.
            textView.growContentWidth(to: MonoMetrics.width(of: editedLine(of: textView)))
            parent.text = text
            colourViewport()
        }

        // The line the caret is on, which is the only one an edit can have made longer.
        private func editedLine(of textView: NSTextView) -> String {
            let text = textView.string as NSString
            let line = lineIndex.line(at: textView.selectedRange().location)
            return text.substring(with: lineIndex.range(of: line, length: text.length))
        }

        // AppKit posts the bounds change from inside its own layout pass, which is reading
        // the storage this would write to. Colouring on the next turn of the run loop keeps
        // the two apart: writing mid-pass leaves work behind that the pass then has to redo,
        // and it scrolls to keep up, which posts another bounds change and never settles.
        @objc func viewportMoved() {
            gutter?.needsDisplay = true
            pane?.blameColumn.scrolled()
            guard !colourQueued else { return }
            colourQueued = true
            Task { @MainActor in
                self.colourQueued = false
                self.colourViewport()
            }
        }

        // MARK: - Colour

        // Only the lines on screen are coloured, and only when asked. A file is scrolled
        // far more often than it is edited, and a screenful is small enough to redo every
        // time rather than keep track of what was already done.
        private func colourViewport() {
            guard !colouring, let textView, let storage = textView.textStorage,
                  let layoutManager = textView.layoutManager,
                  let container = textView.textContainer else { return }
            colouring = true
            defer { colouring = false }

            let viewport = textView.verticalViewport.insetBy(dx: 0, dy: -screenfulMargin)
            let glyphs = layoutManager.glyphRange(forBoundingRect: viewport, in: container)
            let characters = layoutManager.characterRange(forGlyphRange: glyphs,
                                                          actualGlyphRange: nil)
            let first = lineIndex.line(at: characters.location)
            let last = lineIndex.line(at: max(characters.location, NSMaxRange(characters) - 1))
            let range = NSRange(location: lineIndex.start(of: first),
                                length: NSMaxRange(lineIndex.range(of: last, length: storage.length))
                                    - lineIndex.start(of: first))
            guard range.length > 0 else { return }

            // Only the colours are rewritten. The type and the spacing are set once when the
            // file is loaded and left alone, because changing either is a layout change: it
            // moves the glyphs, which resizes the pane around them, which scrolls, which asks
            // for another pass. Colour on its own changes nothing the layout has to measure.
            storage.beginEditing()
            storage.removeAttribute(.backgroundColor, range: range)
            storage.addAttribute(.foregroundColor, value: CodeEditorStyle.plain, range: range)
            if let language { colour(first...last, language: language, in: storage) }
            highlightMatches(within: range, in: storage)
            storage.endEditing()
        }

        private func colour(_ lines: ClosedRange<Int>, language: CodeLanguage,
                            in storage: NSTextStorage) {
            let text = storage.string as NSString
            readStates(upTo: lines.upperBound, language: language, in: text)

            for line in lines where line < lineIndex.count {
                let lineRange = lineIndex.range(of: line, length: text.length)
                let code = text.substring(with: lineRange).withoutNewline
                guard code.utf8.count <= CodeHighlight.sizeLimit else { continue }
                var state = states[min(line, states.count - 1)]
                storage.paintCode(code, at: lineRange.location, language: language, state: &state)
            }
        }

        // Reading a line is what tells you the state the next one starts in, so getting to
        // a line the highlighter has not seen means reading everything between. Scrolling
        // down pays for one screenful at a time; jumping to the end of a long file pays
        // for the gap once and then picks up from there.
        private func readStates(upTo line: Int, language: CodeLanguage, in text: NSString) {
            while states.count <= line, states.count < lineIndex.count {
                let known = states.count - 1
                var state = states[known]
                let code = text.substring(with: lineIndex.range(of: known, length: text.length))
                    .withoutNewline
                if code.utf8.count <= CodeHighlight.sizeLimit {
                    _ = CodeHighlight.tokens(in: code, language: language, state: &state)
                }
                states.append(state)
            }
        }

        private func highlightMatches(within range: NSRange, in storage: NSTextStorage) {
            for (index, match) in matches.enumerated() {
                let visible = NSIntersectionRange(match, range)
                guard visible.length > 0 else { continue }
                storage.addAttribute(.backgroundColor,
                                     value: index == currentMatch
                                        ? CodeEditorStyle.currentMatch : CodeEditorStyle.match,
                                     range: visible)
            }
        }
    }
}

// Colouring reaches beyond the pane so a short scroll lands on lines that already have
// their colour, instead of flashing plain for a frame.
private let screenfulMargin: CGFloat = 400

private extension String {
    // The highlighter reads one line at a time, and the newline that ends it is not part
    // of the line.
    var withoutNewline: Substring {
        hasSuffix("\n") ? dropLast() : self[...]
    }
}

// The type and colours every line starts from, before the highlighter puts its tokens
// back on top.
@MainActor
enum CodeEditorStyle {
    static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    static let rulerFont = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
    // The room between the pane's edge, or the line numbers, and the text.
    static let inset = NSSize(width: 10, height: 8)
    static let lineHeight = NSLayoutManager().defaultLineHeight(for: font)

    // The colour of anything the highlighter has no token for.
    static let plain = NSColor.labelColor

    static let base: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: plain,
        .paragraphStyle: paragraphStyle
    ]

    static func attributes(scale: CGFloat) -> [NSAttributedString.Key: Any] {
        guard scale != 1 else { return base }
        var attributes = base
        attributes[.font] = NSFont.monospacedSystemFont(ofSize: font.pointSize * scale, weight: .regular)
        let paragraph = paragraphStyle.mutableCopy() as! NSMutableParagraphStyle
        paragraph.defaultTabInterval *= scale
        attributes[.paragraphStyle] = paragraph
        return attributes
    }

    static let match = NSColor(Theme.secret).withAlphaComponent(0.24)
    static let currentMatch = NSColor(Theme.secret).withAlphaComponent(0.52)

    // A tab is four columns wide, which is how most of the code this app opens is written.
    static let paragraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.tabStops = []
        style.defaultTabInterval = 4 * font.maximumAdvancement.width
        style.lineBreakMode = .byClipping
        return style
    }()
}

// The document itself. Its width is set from measured text rather than from layout, and
// never falls below the pane, so a click to the right of a short line still lands on that
// line and the caret has somewhere to sit.
final class CodeDocumentView: NSTextView {
    private var contentWidth: CGFloat = 0
    var onFind: (() -> Void)?
    var onGutterMenu: ((CGPoint) -> Void)?

    // The line numbers lie over the leading inset, so a right-click there reaches this
    // view. It is theirs, and gets the app's menu instead of the text's.
    override func menu(for event: NSEvent) -> NSMenu? {
        if let onGutterMenu, let scrollView = enclosingScrollView, let content = window?.contentView,
           scrollView.convert(event.locationInWindow, from: nil).x < textContainerInset.width - CodeEditorStyle.inset.width {
            onGutterMenu(FrameAnchor.fromTop(content.convert(event.locationInWindow, from: nil), in: content))
            return nil
        }
        return super.menu(for: event)
    }

    // MARK: - Where lines are

    // The first and last line with any part in sight.
    func visibleLines(in index: LineIndex) -> ClosedRange<Int>? {
        guard let layoutManager, let container = textContainer else { return nil }
        let glyphs = layoutManager.glyphRange(forBoundingRect: verticalViewport, in: container)
        let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        return index.line(at: characters.location)...index.line(at: max(characters.location, NSMaxRange(characters) - 1))
    }

    // From the top of the first line to the bottom of the last, in this view's own
    // coordinates. Read from the layout, so a line made taller by a fallback font is
    // still where this says.
    func span(ofLines lines: Range<Int>, in index: LineIndex) -> ClosedRange<CGFloat>? {
        guard !lines.isEmpty, let top = fragment(ofLine: lines.lowerBound, in: index),
              let bottom = fragment(ofLine: lines.upperBound - 1, in: index) else { return nil }
        let origin = textContainerInset.height
        return origin + top.minY...origin + max(top.minY, bottom.maxY)
    }

    private func fragment(ofLine line: Int, in index: LineIndex) -> NSRect? {
        guard let layoutManager, let length = textStorage?.length, line >= 0, line < index.count else { return nil }
        let start = index.start(of: line)
        // An empty last line has no glyph of its own.
        guard start < length else {
            let extra = layoutManager.extraLineFragmentRect
            return extra.height > 0 ? extra : nil
        }
        return layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: start),
                                              effectiveRange: nil)
    }

    // The line at a height in this view, or nil above the first and below the last.
    func line(atY y: CGFloat, in index: LineIndex) -> Int? {
        guard let layoutManager, let container = textContainer, let length = textStorage?.length, length > 0
        else { return nil }
        let point = NSPoint(x: 0, y: y - textContainerInset.height)
        guard point.y >= 0 else { return nil }
        let glyph = layoutManager.glyphIndex(for: point, in: container)
        guard point.y < layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).maxY else { return nil }
        return index.line(at: layoutManager.characterIndexForGlyph(at: glyph))
    }

    override func keyDown(with event: NSEvent) {
        // AppKit binds Ctrl+F to moving the caret, which can bypass SwiftUI shortcuts.
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .control, event.charactersIgnoringModifiers?.lowercased() == "f",
           let onFind {
            onFind()
            return
        }
        super.keyDown(with: event)
    }

    // Horizontal scrolling changes which columns are visible, not which lines are on
    // screen. TextKit's lazy layout must cover the full width or it can discard every
    // short line when the viewport moves past its last glyph. The layout manager measures
    // from the top of the text, which sits below this view's top by the inset.
    var verticalViewport: NSRect {
        NSRect(x: bounds.minX, y: visibleRect.minY - textContainerInset.height,
               width: bounds.width, height: visibleRect.height)
    }

    func setContentWidth(_ width: CGFloat) {
        contentWidth = width
        setFrameSize(frame.size)
    }

    func growContentWidth(to width: CGFloat) {
        guard width > contentWidth else { return }
        setContentWidth(width)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let pane = enclosingScrollView?.contentSize.width ?? 0
        let wanted = contentWidth + textContainerInset.width * 2 + 4
        super.setFrameSize(NSSize(width: max(wanted, pane), height: newSize.height))
    }

    func scrollToTop() {
        guard let scrollView = enclosingScrollView else { return }
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard let clip = enclosingScrollView?.contentView else { return }
        clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(paneResized),
                                               name: NSView.frameDidChangeNotification, object: clip)
    }

    // A widened pane has to reach the new edge; a narrowed one lets go of width the text
    // never needed.
    @objc private func paneResized() { setFrameSize(frame.size) }
}

// NSScrollView reserves parts of its surface for native rulers and scrollers. Keeping the
// gutter in a plain parent view avoids that machinery while still pinning it over the
// leading edge of the text. The blame column stands before both and is shut at no
// width, so opening it moves the numbers and the text across together.
final class CodeEditorPane: NSView {
    let scrollView: NSScrollView
    let gutter: LineNumberGutter
    let blameColumn = BlameColumnView()
    let blameBands = BlameBandsView()
    private let blameWidth: NSLayoutConstraint

    init(scrollView: NSScrollView, gutter: LineNumberGutter) {
        self.scrollView = scrollView
        self.gutter = gutter
        blameWidth = blameColumn.widthAnchor.constraint(equalToConstant: 0)
        super.init(frame: .zero)

        blameColumn.textView = scrollView.documentView as? CodeDocumentView
        blameColumn.bands = blameBands
        addSubview(scrollView)
        addSubview(gutter, positioned: .above, relativeTo: scrollView)
        addSubview(blameColumn, positioned: .above, relativeTo: gutter)
        addSubview(blameBands, positioned: .above, relativeTo: blameColumn)
        for view in [scrollView, gutter, blameColumn, blameBands] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            blameColumn.leadingAnchor.constraint(equalTo: leadingAnchor),
            blameColumn.topAnchor.constraint(equalTo: topAnchor),
            blameColumn.bottomAnchor.constraint(equalTo: bottomAnchor),
            blameWidth,
            scrollView.leadingAnchor.constraint(equalTo: blameColumn.trailingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            gutter.leadingAnchor.constraint(equalTo: blameColumn.trailingAnchor),
            gutter.topAnchor.constraint(equalTo: topAnchor),
            gutter.bottomAnchor.constraint(equalTo: bottomAnchor),
            blameBands.leadingAnchor.constraint(equalTo: leadingAnchor),
            blameBands.trailingAnchor.constraint(equalTo: trailingAnchor),
            blameBands.topAnchor.constraint(equalTo: topAnchor),
            blameBands.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    var blameIsShown: Bool { blameWidth.constant > 0 }

    // The width eases without the overshoot a control has, since text that slides past
    // its place and back reads as a wobble. Shutting is quicker than opening.
    func setBlameShown(_ shown: Bool, animated: Bool) {
        let width = shown ? BlameMetrics.column : 0
        guard blameWidth.constant != width else { return }
        guard animated, window != nil else {
            blameWidth.constant = width
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = shown ? Motion.controlDuration : Motion.leaveDuration
            context.timingFunction = CAMediaTimingFunction(name: shown ? .easeOut : .easeIn)
            context.allowsImplicitAnimation = true
            blameWidth.animator().constant = width
            layoutSubtreeIfNeeded()
        }
    }
}

// The line numbers sit above the scroll view rather than inside its document, so the
// gutter stays put when the pane is scrolled sideways.
final class LineNumberGutter: NSView {
    private weak var textView: CodeDocumentView?

    private(set) var thickness: CGFloat = 30

    // Set by the pane whenever the document changes: the gutter cannot work out which line
    // a character belongs to on its own.
    var index = LineIndex("") {
        didSet {
            guard index != oldValue else { return }
            thickness = max(30, MonoMetrics.width(of: "\(index.count)",
                                                  font: CodeEditorStyle.rulerFont) + 16)
            invalidateIntrinsicContentSize()
            if let textView {
                var inset = textView.textContainerInset
                inset.width = thickness + 10
                textView.textContainerInset = inset
                textView.setFrameSize(textView.frame.size)
            }
            needsDisplay = true
        }
    }

    init(textView: CodeDocumentView) {
        self.textView = textView
        super.init(frame: NSRect(x: 0, y: 0, width: thickness, height: 0))
        // A view is free to paint outside its own bounds, and this one fills the rect it is
        // handed. Left unclipped it covers the text, and everything else in the window with
        // it, on any redraw that asks for more than the gutter's own column.
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: thickness, height: NSView.noIntrinsicMetric)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // One number and where it goes. Which lines are showing is this view's own working
    // out, kept apart from the drawing so it can be checked without a screen.
    struct Label: Equatable {
        let number: Int
        let y: CGFloat
        let height: CGFloat
    }

    func visibleLabels() -> [Label] {
        guard let textView,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return [] }

        // The gutter and the text scroll together but are separate views, so every
        // fragment's position has to be brought back into this one's coordinates.
        let offset = convert(NSPoint.zero, from: textView).y + textView.textContainerInset.height
        // Layout is lazy, so the lines about to be numbered may not exist yet.
        let viewport = textView.verticalViewport
        layoutManager.ensureLayout(forBoundingRect: viewport, in: container)
        let glyphs = layoutManager.glyphRange(forBoundingRect: viewport, in: container)

        var labels: [Label] = []
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, glyphRange, _ in
            let character = layoutManager.characterIndexForGlyph(at: glyphRange.location)
            let line = self.index.line(at: character)
            // Nothing wraps here, so a fragment that does not begin a line is a stray and
            // numbering it would repeat the number above.
            guard self.index.start(of: line) == character else { return }
            labels.append(Label(number: line + 1, y: offset + fragment.minY,
                                height: fragment.height))
        }

        // A file ending in a newline leaves an empty last line with no glyphs of its own,
        // so the loop above cannot reach it. It only gets a number when it is actually in
        // the viewport: on a long file scrolled to the middle it sits far below.
        let extra = layoutManager.extraLineFragmentRect
        if layoutManager.extraLineFragmentTextContainer != nil,
           viewport.intersects(
               extra.offsetBy(dx: 0, dy: textView.textContainerInset.height)) {
            labels.append(Label(number: index.count, y: offset + extra.minY,
                                height: extra.height))
        }
        return labels
    }

    override func draw(_ rect: NSRect) {
        Theme.backgroundNSColor.setFill()
        rect.fill()
        NSColor(Theme.border).setFill()
        NSRect(x: bounds.maxX - 1, y: rect.minY, width: 1, height: rect.height).fill()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: CodeEditorStyle.rulerFont,
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        for label in visibleLabels() {
            let text = "\(label.number)" as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: bounds.maxX - size.width - 9,
                                  y: label.y + (label.height - size.height) / 2),
                      withAttributes: attributes)
        }
    }

}

// Monospaced text is as wide as its longest line, so one measurement sizes a whole file
// without laying any of it out first.
@MainActor
enum MonoMetrics {
    // Measured with the pane's tab stops, so an indented line is as wide here as it is
    // once it is drawn.
    static func width(of text: String, font: NSFont = CodeEditorStyle.font) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [
            .font: font,
            .paragraphStyle: CodeEditorStyle.paragraphStyle
        ]).width)
    }

    static func width(ofLongestIn text: String) -> CGFloat {
        var longest: Substring = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false)
        where line.utf8.count > longest.utf8.count {
            longest = line
        }
        return width(of: String(longest))
    }
}
