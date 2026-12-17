import AppKit
import QuartzCore
import SwiftUI
import StationCore

// What the blame column draws: one entry for each stretch of lines by one commit.
struct BlameColumnModel: Equatable {
    struct Run: Equatable {
        enum Kind: Equatable {
            // A commit, with the step of its age: 0 is the newest.
            case commit(step: Int)
            case uncommitted
            case newFile
        }

        // The same for every run of one commit, so they light up together.
        let key: String
        let kind: Kind
        let lines: Range<Int>
        // The day, or the words that stand in for it on lines with no commit.
        let date: String
        let author: String
        let spoken: String
    }

    var runs: [Run] = []
    // Goes up each time git's answer lands, so the arrival plays once for each.
    var landings = 0
}

// What the column asks of the pane around it. The rectangle and the point are in the
// window, measured from the top the way SwiftUI counts.
struct BlameColumnActions {
    var peek: (BlameColumnModel.Run, _ line: Int, _ rect: CGRect) -> Void = { _, _, _ in }
    var endPeek: () -> Void = {}
    var isPeeking: () -> Bool = { false }
    var menu: (BlameColumnModel.Run?, CGPoint) -> Void = { _, _ in }
}

// A place in the file to scroll to and mark for a moment. The token tells two jumps to
// the same lines apart.
struct BlameJump: Equatable {
    let lines: Range<Int>
    let token: Int
}

// The column beside the line numbers. It is drawn in layers from the text view's own
// layout, so every label sits on its line at any text size and follows the scroll.
// A run's label stays at the top of the pane for as long as its lines are passing.
final class BlameColumnView: NSView {
    weak var textView: CodeDocumentView?
    weak var bands: BlameBandsView?
    var actions = BlameColumnActions()
    var reduceMotion = false
    // Off while the column is shut, so a pointer crossing its edge lights nothing.
    var isOn = false {
        didSet { if !isOn { clearHover() } }
    }

    var index = LineIndex("") {
        didSet { if index != oldValue { refresh() } }
    }

    private(set) var model = BlameColumnModel()
    private var parts: [Int: RunParts] = [:]
    private let edge = CALayer()
    private let focusRing = CALayer()
    private var hover: (run: Int, line: Int)?
    private var rest: Task<Void, Never>?
    private var focused: Int?
    private var flash: (lines: Range<Int>, until: Date)?

    private static let font = NSFont.monospacedSystemFont(ofSize: Typography.Size.caption, weight: .regular)
    private static let strongFont = NSFont.monospacedSystemFont(ofSize: Typography.Size.caption, weight: .semibold)
    // A full date in the system's own fixed-width face runs a fraction past the slot, and
    // a date cut short to "29 Jun 20..." says nothing, so the slot grows to hold one.
    private static let dateWidth = max(BlameMetrics.date,
                                       ("00 Mmm 0000" as NSString).size(withAttributes: [.font: strongFont]).width.rounded(.up))
    private static let wordsFont = NSFont.systemFont(ofSize: Typography.Size.caption, weight: .semibold)
    private static let textHeight = ceil(font.ascender - font.descender + font.leading)

    private final class RunParts {
        let rail = CALayer()
        let label = CALayer()
        let date = CATextLayer()
        let author = CATextLayer()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(edge)
        focusRing.borderWidth = 2
        focusRing.cornerRadius = Radius.tag
        focusRing.isHidden = true
        layer?.addSublayer(focusRing)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Blame")
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    // MARK: - Content

    func show(_ model: BlameColumnModel, landing: Bool) {
        let changed = model != self.model
        self.model = model
        if changed {
            hover = nil
            parts.values.forEach(remove)
            parts = [:]
            if let focused, !model.runs.indices.contains(focused) { self.focused = nil }
        }
        refresh()
        if landing { land() }
    }

    override func layout() {
        super.layout()
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        parts.values.forEach(remove)
        parts = [:]
        refresh()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for part in parts.values {
            part.date.contentsScale = scale
            part.author.contentsScale = scale
        }
    }

    // Puts every run in sight where its lines are. Called for each scroll, so layers are
    // kept and moved, and nothing here animates.
    func refresh() {
        guard let textView else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        colours { edge.backgroundColor = NSColor(Theme.hairline).cgColor }
        edge.frame = CGRect(x: BlameMetrics.column - 1, y: 0, width: 1, height: bounds.height)

        let offset = convert(NSPoint.zero, from: textView).y
        var seen: Set<Int> = []
        var washes: [ClosedRange<CGFloat>] = []
        let litKey = hover.map { model.runs[$0.run].key }
        if let visible = textView.visibleLines(in: index) {
            for (number, run) in model.runs.enumerated()
            where run.lines.lowerBound <= visible.upperBound && run.lines.upperBound > visible.lowerBound {
                guard let span = textView.span(ofLines: run.lines, in: index),
                      let first = textView.span(ofLines: run.lines.lowerBound..<run.lines.lowerBound + 1, in: index)
                else { continue }
                seen.insert(number)
                let top = offset + span.lowerBound
                let bottom = offset + span.upperBound
                let lineHeight = first.upperBound - first.lowerBound
                let part = parts[number] ?? make(run)
                parts[number] = part
                let lit = run.key == litKey
                place(part, run: run, top: top, bottom: bottom, lineHeight: lineHeight, lit: lit)
                if lit { washes.append(top...bottom) }
                if focused == number {
                    focusRing.frame = part.label.frame.insetBy(dx: Space.xxs, dy: 0)
                }
            }
        }
        for (number, part) in parts where !seen.contains(number) {
            remove(part)
            parts[number] = nil
        }
        focusRing.isHidden = focused.map { !seen.contains($0) } ?? true
        colours { focusRing.borderColor = NSColor(Theme.accent).cgColor }

        let hoverSpan = hover.flatMap { textView.span(ofLines: $0.line..<$0.line + 1, in: index) }
            .map { offset + $0.lowerBound...offset + $0.upperBound }
        var flashSpan: ClosedRange<CGFloat>?
        if let flash, flash.until > Date(), let span = textView.span(ofLines: flash.lines, in: index) {
            flashSpan = offset + span.lowerBound...offset + span.upperBound
        }
        let tint = hover.map { washColour(model.runs[$0.run].kind) }
        bands?.place(line: hoverSpan, washes: washes, tint: tint, flash: flashSpan)
    }

    private func make(_ run: BlameColumnModel.Run) -> RunParts {
        let part = RunParts()
        let scale = window?.backingScaleFactor ?? 2
        part.rail.anchorPoint = .zero
        part.rail.cornerRadius = BlameMetrics.rail / 2
        part.rail.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        part.label.anchorPoint = .zero
        for text in [part.date, part.author] {
            text.contentsScale = scale
            text.fontSize = Typography.Size.caption
            text.truncationMode = .end
            text.anchorPoint = .zero
            part.label.addSublayer(text)
        }
        part.date.string = run.date
        part.author.string = run.author
        colours {
            switch run.kind {
            case .commit(let step):
                part.date.font = step == 0 ? Self.strongFont : Self.font
                part.date.foregroundColor = NSColor(step == 0 ? Theme.accent : Theme.secondaryText).cgColor
            case .uncommitted:
                part.date.font = Self.wordsFont
                part.date.foregroundColor = NSColor(Theme.attentionText).cgColor
            case .newFile:
                part.date.font = Self.wordsFont
                part.date.foregroundColor = NSColor(Theme.addition).cgColor
            }
        }
        layer?.insertSublayer(part.rail, below: edge)
        layer?.insertSublayer(part.label, below: edge)
        return part
    }

    private func remove(_ part: RunParts) {
        part.rail.removeFromSuperlayer()
        part.label.removeFromSuperlayer()
    }

    private func place(_ part: RunParts, run: BlameColumnModel.Run, top: CGFloat, bottom: CGFloat,
                       lineHeight: CGFloat, lit: Bool) {
        let width = lit ? BlameMetrics.railLit : BlameMetrics.rail
        part.rail.frame = CGRect(x: 0, y: top + BlameMetrics.railInset, width: width,
                                 height: max(0, bottom - top - BlameMetrics.railInset * 2))
        colours {
            part.rail.backgroundColor = railColour(run.kind, lit: lit)
            part.author.foregroundColor = NSColor.labelColor.withAlphaComponent(lit ? 1 : 0.82).cgColor
        }
        part.author.font = lit ? Self.strongFont : Self.font

        // The label stays in sight at the top of the pane until its last line gets there.
        let y = min(max(top, 0), bottom - lineHeight)
        part.label.frame = CGRect(x: 0, y: y, width: BlameMetrics.column, height: lineHeight)
        let textY = (lineHeight - Self.textHeight) / 2
        let room = BlameMetrics.column - BlameMetrics.labelLeading - BlameMetrics.labelTrailing
        let named = !run.author.isEmpty
        let dateWidth = named ? Self.dateWidth : room
        part.date.frame = CGRect(x: BlameMetrics.labelLeading, y: textY, width: dateWidth, height: Self.textHeight)
        part.author.frame = CGRect(x: BlameMetrics.labelLeading + dateWidth + BlameMetrics.labelGap, y: textY,
                                   width: max(0, room - dateWidth - BlameMetrics.labelGap), height: Self.textHeight)
    }

    private func railColour(_ kind: BlameColumnModel.Run.Kind, lit: Bool) -> CGColor {
        switch kind {
        case .commit(let step):
            NSColor(Theme.accent).withAlphaComponent(lit ? 1 : BlameMetrics.heat(step: step)).cgColor
        case .uncommitted: NSColor(Theme.attention).cgColor
        case .newFile: NSColor(Theme.addition).cgColor
        }
    }

    private func washColour(_ kind: BlameColumnModel.Run.Kind) -> CGColor {
        var colour = CGColor.clear
        colours {
            colour = switch kind {
            case .commit: NSColor(Theme.accent).withAlphaComponent(BlameMetrics.wash).cgColor
            case .uncommitted: NSColor(Theme.attention).withAlphaComponent(BlameMetrics.uncommittedWash).cgColor
            case .newFile: NSColor(Theme.addition).withAlphaComponent(BlameMetrics.wash).cgColor
            }
        }
        return colour
    }

    // A layer keeps the colour it was handed, so each one is read under the appearance
    // the view is drawn in.
    private func colours(_ work: () -> Void) {
        effectiveAppearance.performAsCurrentDrawingAppearance(work)
    }

    // Where a run's rail and label have been put, for a run in sight.
    func placement(ofRun number: Int) -> (rail: CGRect, label: CGRect)? {
        parts[number].map { ($0.rail.frame, $0.label.frame) }
    }

    // MARK: - Arrival

    // Labels land from the leading edge and rails draw downward, top to bottom, each a
    // step after the one above. Under Reduce Motion the labels only fade.
    private func land() {
        let now = CACurrentMediaTime()
        for (turn, number) in parts.keys.sorted().enumerated() {
            guard let part = parts[number] else { continue }
            let start = now + Double(min(turn, BlameMetrics.turnLimit)) * Motion.stagger
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Motion.revealDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fade.beginTime = start
            fade.fillMode = .backwards
            part.label.add(fade, forKey: "land.fade")
            guard !reduceMotion else { continue }

            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = -BlameMetrics.labelTravel
            slide.toValue = 0
            slide.duration = Motion.drawDuration
            slide.timingFunction = Motion.drawCurve
            slide.beginTime = start
            slide.fillMode = .backwards
            part.label.add(slide, forKey: "land.slide")

            let draw = CABasicAnimation(keyPath: "bounds.size.height")
            draw.fromValue = 0
            draw.toValue = part.rail.bounds.height
            draw.duration = Motion.drawDuration
            draw.timingFunction = Motion.drawCurve
            draw.beginTime = start
            draw.fillMode = .backwards
            part.rail.add(draw, forKey: "land.draw")
        }
    }

    // MARK: - Jumps

    func mark(_ lines: Range<Int>) {
        flash = (lines, Date().addingTimeInterval(Motion.washDuration))
        refresh()
        bands?.playFlash()
    }

    // MARK: - Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { track(event) }
    override func mouseMoved(with event: NSEvent) { track(event) }

    override func mouseExited(with event: NSEvent) {
        clearHover()
        actions.endPeek()
    }

    private func run(at point: NSPoint) -> (run: Int, line: Int)? {
        guard isOn, let textView,
              let line = textView.line(atY: textView.convert(point, from: self).y, in: index),
              let run = model.runs.firstIndex(where: { $0.lines.contains(line) }) else { return nil }
        return (run, line)
    }

    private func track(_ event: NSEvent) {
        let found = run(at: convert(event.locationInWindow, from: nil))
        guard found?.line != hover?.line else { return }
        setHover(found)
        rest?.cancel()
        guard let found else {
            actions.endPeek()
            return
        }
        // A card that is already up follows the pointer. One that is not waits for the
        // pointer to rest, so crossing the column on the way elsewhere opens nothing.
        if actions.isPeeking() {
            peek(found.run, line: found.line)
        } else {
            rest = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(BlameMetrics.rest))
                guard !Task.isCancelled, let self, self.hover?.line == found.line else { return }
                self.peek(found.run, line: found.line)
            }
        }
    }

    // The line under the pointer may have changed without the pointer moving.
    func scrolled() {
        refresh()
        guard hover != nil, let window else { return }
        rest?.cancel()
        setHover(run(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    }

    private func setHover(_ found: (run: Int, line: Int)?) {
        let relit = found.map { model.runs[$0.run].key } != hover.map { model.runs[$0.run].key }
        hover = found
        // The line fills at once. The wash and the rails settle on the hover curve.
        refresh()
        if relit { bands?.fadeWashes() }
    }

    private func clearHover() {
        rest?.cancel()
        guard hover != nil else { return }
        setHover(nil)
    }

    private func peek(_ number: Int, line: Int) {
        guard model.runs.indices.contains(number), let textView, let content = window?.contentView,
              let span = textView.span(ofLines: line..<line + 1, in: index) else { return }
        let offset = convert(NSPoint.zero, from: textView).y
        let rect = CGRect(x: 0, y: offset + span.lowerBound, width: bounds.width,
                          height: span.upperBound - span.lowerBound)
        actions.peek(model.runs[number], line, FrameAnchor.fromTop(convert(rect, to: content), in: content))
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return openMenu(event) }
        guard let found = run(at: convert(event.locationInWindow, from: nil)) else { return }
        rest?.cancel()
        setHover(found)
        peek(found.run, line: found.line)
    }

    override func rightMouseDown(with event: NSEvent) { openMenu(event) }

    // AppKit asks for a menu on right-click and would put up its own if given one.
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    private func openMenu(_ event: NSEvent) {
        guard let content = window?.contentView else { return }
        let found = run(at: convert(event.locationInWindow, from: nil))
        let point = content.convert(event.locationInWindow, from: nil)
        actions.menu(found.map { model.runs[$0.run] }, FrameAnchor.fromTop(point, in: content))
    }

    // MARK: - Keyboard

    // The keyboard can come here. A click only reads a line, and must not take the caret
    // out of the text, so the column turns the window's offer down while one is landing.
    override var acceptsFirstResponder: Bool {
        guard isOn, !model.runs.isEmpty else { return false }
        return NSApp.currentEvent?.type != .leftMouseDown && NSApp.currentEvent?.type != .rightMouseDown
    }

    override func becomeFirstResponder() -> Bool {
        guard acceptsFirstResponder else { return false }
        focus(focused ?? parts.keys.min() ?? 0)
        return true
    }

    override func resignFirstResponder() -> Bool {
        focused = nil
        refresh()
        actions.endPeek()
        return true
    }

    override func keyDown(with event: NSEvent) {
        let number = focused ?? 0
        switch event.keyCode {
        case 125: focus(min(number + 1, model.runs.count - 1))
        case 126: focus(max(number - 1, 0))
        case 36, 49: focus(number)
        // The menu key, and Shift-F10 where a keyboard has none.
        case 110,
             109 where event.modifierFlags.contains(.shift):
            guard model.runs.indices.contains(number), let content = window?.contentView else { return }
            let frame = FrameAnchor.fromTop(convert(focusRing.frame, to: content), in: content)
            actions.menu(model.runs[number], CGPoint(x: frame.minX + BlameMetrics.labelLeading, y: frame.maxY))
        default: super.keyDown(with: event)
        }
    }

    private func focus(_ number: Int) {
        guard model.runs.indices.contains(number), let textView else { return }
        focused = number
        let run = model.runs[number]
        // Brought into sight first, since only runs in sight have a label to ring.
        if let span = textView.span(ofLines: run.lines.lowerBound..<run.lines.lowerBound + 1, in: index) {
            textView.scrollToVisible(NSRect(x: textView.visibleRect.minX, y: span.lowerBound,
                                            width: 1, height: span.upperBound - span.lowerBound))
        }
        refresh()
        peek(number, line: run.lines.lowerBound)
        NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
    }

    // MARK: - Accessibility

    override func accessibilityChildren() -> [Any]? {
        guard let window else { return [] }
        return parts.keys.sorted().compactMap { number in
            guard let part = parts[number], model.runs.indices.contains(number) else { return nil }
            let frame = window.convertToScreen(convert(part.label.frame, to: nil))
            return NSAccessibilityElement.element(withRole: .staticText, frame: frame,
                                                  label: model.runs[number].spoken, parent: self)
        }
    }
}

// The washes that run the width of the pane: the line under the pointer, every line of
// its commit, and the mark left on lines that were jumped to. It sits over the text and
// the line numbers, faint enough to read through, and takes no clicks.
final class BlameBandsView: NSView {
    private let line = CALayer()
    private let flash = CALayer()
    private var washes: [CALayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        line.opacity = 0
        flash.opacity = 0
        layer?.addSublayer(line)
        layer?.addSublayer(flash)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(line span: ClosedRange<CGFloat>?, washes spans: [ClosedRange<CGFloat>], tint: CGColor?,
               flash flashSpan: ClosedRange<CGFloat>?) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            // The same fill a row takes under the pointer.
            line.backgroundColor = NSColor.labelColor.withAlphaComponent(BlameMetrics.lineFill).cgColor
            flash.backgroundColor = NSColor(Theme.accent).withAlphaComponent(BlameMetrics.flash).cgColor
        }
        if let span {
            line.frame = CGRect(x: 0, y: span.lowerBound, width: bounds.width, height: span.upperBound - span.lowerBound)
        }
        line.opacity = span == nil ? 0 : 1
        if let flashSpan {
            flash.frame = CGRect(x: 0, y: flashSpan.lowerBound, width: bounds.width,
                                 height: flashSpan.upperBound - flashSpan.lowerBound)
        }
        while washes.count < spans.count {
            let wash = CALayer()
            layer?.insertSublayer(wash, below: line)
            washes.append(wash)
        }
        while washes.count > spans.count { washes.removeLast().removeFromSuperlayer() }
        for (wash, span) in zip(washes, spans) {
            wash.backgroundColor = tint
            wash.frame = CGRect(x: 0, y: span.lowerBound, width: bounds.width, height: span.upperBound - span.lowerBound)
        }
    }

    // A commit's washes come up on the hover curve when the pointer reaches it.
    func fadeWashes() {
        for wash in washes {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Motion.hoverDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            wash.add(fade, forKey: "hover")
        }
    }

    func playFlash() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = Motion.washDuration
        fade.timingFunction = Motion.drawCurve
        flash.add(fade, forKey: "flash")
    }
}

// Bars in the blame column's place while git is being asked, with a streak running
// along the top. Drawn only once the read has gone on long enough to be noticed.
struct BlameReadingPlaceholder: View {
    private static let widths = [LoadingMetrics.figure, LoadingMetrics.word, LoadingMetrics.gutter * 2,
                                 LoadingMetrics.label, LoadingMetrics.word]

    var body: some View {
        GeometryReader { geometry in
            let lineHeight = CodeEditorStyle.lineHeight
            let count = max(0, Int((geometry.size.height - CodeEditorStyle.inset.height) / lineHeight))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<count, id: \.self) { row in
                    HStack(spacing: BlameMetrics.labelGap) {
                        GhostBar(width: LoadingMetrics.word, height: LoadingMetrics.softLine, step: row)
                        GhostBar(width: Self.widths[row % Self.widths.count], height: LoadingMetrics.softLine,
                                 soft: true, step: row)
                    }
                    .frame(height: lineHeight)
                }
            }
            .padding(.leading, BlameMetrics.labelLeading)
            .padding(.top, CodeEditorStyle.inset.height)
        }
        .frame(width: BlameMetrics.column)
        .overlay(alignment: .top) {
            CometLine(colour: Theme.accent).frame(height: LoadingMetrics.rule)
        }
        .clipped()
        .accessibilityElement()
        .accessibilityLabel("Reading blame")
    }
}
