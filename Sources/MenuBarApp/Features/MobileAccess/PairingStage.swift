import AppKit
import QuartzCore
import SwiftUI
import StationCore

// What the stage on the pairing dialog shows.
enum PairingStagePose: Equatable {
    // Nothing is shared: the app mark on the station picture.
    case mark
    // Sharing could not start. The picture greys so the box beside it is what is read.
    case faded
    // The code is out for a phone to scan.
    case code
    // A phone is on the code, so the code is folded back into the mark.
    case live
    // The phone was on the code and has dropped, and the code still works.
    case away
}

// The left half of the pairing dialog: the station picture with the app mark on it, which
// unfolds into the code when sharing starts and folds back once a phone is on it. The mark
// and the code are one drawing, so each square of the code leaves from the dot of the mark
// nearest to it instead of the code fading in over the mark.
struct PairingStage: View {
    let pose: PairingStagePose
    let artwork: CodeArtwork?
    let address: String?
    let link: URL?
    let expiresAt: Date?
    let lifetime: TimeInterval?
    var onCopy: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var unfold: CGFloat
    @State private var kept: CodeArtwork?
    @State private var echo: CGFloat = 0
    @State private var copied = false
    @State private var copyReset: Task<Void, Never>?

    init(pose: PairingStagePose, artwork: CodeArtwork?, address: String?, link: URL?,
         expiresAt: Date?, lifetime: TimeInterval?, onCopy: @escaping () -> Void = {}) {
        self.pose = pose
        self.artwork = artwork
        self.address = address
        self.link = link
        self.expiresAt = expiresAt
        self.lifetime = lifetime
        self.onCopy = onCopy
        _unfold = State(initialValue: pose == .code ? 1 : 0)
        _kept = State(initialValue: artwork)
    }

    private var holdsPhone: Bool { pose == .live || pose == .away }

    var body: some View {
        ZStack(alignment: .topLeading) {
            scene
            Tweened(progress: unfold) { progress in
                Canvas { context, _ in
                    CodeArtwork.draw(progress, artwork: kept, in: &context)
                }
            }
            .frame(width: PairingMetrics.stage.width, height: PairingMetrics.stage.height)
            .accessibilityHidden(true)
            if let lifetime {
                TimeRing(expiresAt: expiresAt, lifetime: lifetime)
                    .frame(width: PairingMetrics.stage.width, height: PairingMetrics.stage.height)
                    .opacity(pose == .code ? 1 : 0)
                    .motion(pose == .code ? Motion.reveal.delay(Motion.codeRingDelay) : Motion.leave,
                            value: pose == .code)
                    .accessibilityHidden(true)
            }
            halo
            badge
            stageNote
            addressChip
        }
        .frame(width: PairingMetrics.stage.width, height: PairingMetrics.stage.height)
        .background(Theme.sidebar)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card))
        .onChange(of: artwork) { _, artwork in
            if let artwork { kept = artwork }
        }
        .onChange(of: pose) { old, new in
            let target: CGFloat = new == .code ? 1 : 0
            if target != unfold {
                if reduceMotion {
                    unfold = target
                } else {
                    withAnimation(target > unfold ? Motion.codeUnfold : Motion.codeFold) { unfold = target }
                }
            }
            if new == .live, old != .away {
                echo = 0
                if !reduceMotion {
                    withAnimation(Motion.echo.delay(Motion.echoDelay)) { echo = 1 }
                }
            }
        }
    }

    // MARK: - The picture

    private var scene: some View {
        let height = PairingMetrics.stage.height
        let width = height * StationSceneArt.aspectRatio
        let shift = -(width - PairingMetrics.stage.width) * PairingMetrics.sceneFocus
        let isNight = colorScheme == .dark
        return ZStack(alignment: .topLeading) {
            Group {
                paint(StationSceneArt.day)
                paint(StationSceneArt.night)
                    .opacity(isNight ? 1 : 0)
                    .motion(Motion.ring, value: isNight)
            }
            .frame(width: width, height: height)
            .offset(x: shift)
        }
        .frame(width: PairingMetrics.stage.width, height: height, alignment: .topLeading)
        .saturation(pose == .faded ? 0.1 : pose == .code ? 0.7 : 1)
        .opacity(pose == .faded ? 0.55 : 1)
        .scaleEffect(pose == .code ? PairingMetrics.sceneZoom : 1)
        .overlay(Theme.card.opacity(pose == .code ? 0.5 : 0))
        .clipped()
        .motion(Motion.stageSettle, value: pose)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func paint(_ image: NSImage?) -> some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
        }
    }

    // MARK: - A phone on the code

    // A green ring drawn round the mark over a pale wider line, so it reads on any part of
    // the picture. While the phone is away it turns amber, dashed, and breathes.
    private var halo: some View {
        let side = PairingMetrics.mark + PairingMetrics.haloGap * 2
        let away = pose == .away
        let shape = StageRing(corner: PairingMetrics.haloCorner)
        return ZStack {
            shape
                .stroke(Theme.addition, lineWidth: PairingMetrics.echoLine)
                .scaleEffect(1 + (PairingMetrics.echoReach - 1) * echo)
                .opacity(echo > 0 && echo < 1 ? 0.6 * (1 - echo) : 0)
            shape
                .trim(from: 0, to: holdsPhone ? 1 : 0)
                .stroke(Theme.card, style: StrokeStyle(lineWidth: PairingMetrics.haloUnderLine, lineCap: .round))
                .motion(holdsPhone ? Motion.halo.delay(Motion.haloDelay) : Motion.leave, value: holdsPhone)
            if away {
                Breathing(period: Breath.slowPeriod, depth: Breath.deep) {
                    shape.stroke(Theme.attention, style: StrokeStyle(
                        lineWidth: PairingMetrics.ringLine, lineCap: .round,
                        dash: StageRing.awayDash(side: side)))
                }
            } else {
                shape
                    .trim(from: 0, to: pose == .live ? 1 : 0)
                    .stroke(Theme.addition, style: StrokeStyle(lineWidth: PairingMetrics.ringLine, lineCap: .round))
                    .motion(pose == .live ? Motion.halo.delay(Motion.haloDelay) : Motion.leave,
                            value: pose == .live)
            }
        }
        .frame(width: side, height: side)
        .position(PairingMetrics.markCentre)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // A round badge on the mark's bottom right corner: a tick for a phone that is on, a
    // moon for one that is locked or out of reach.
    private var badge: some View {
        let half = PairingMetrics.mark / 2
        return Image(systemName: pose == .away ? "moon.fill" : "checkmark")
            .font(.system(size: PairingMetrics.badgeGlyph, weight: .heavy))
            .foregroundStyle(Theme.onFill)
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .frame(width: PairingMetrics.badge, height: PairingMetrics.badge)
            .background(Circle().fill(pose == .away ? Theme.attention : Theme.addition))
            .background(Circle().fill(Theme.card).padding(-PairingMetrics.badgeEdge))
            .elevation(.onPicture)
            .motion(Motion.reveal, value: pose == .away)
            .scaleEffect(holdsPhone || reduceMotion ? 1 : 0.4)
            .motion(holdsPhone ? Motion.pop.delay(away ? 0 : Motion.badgeDelay) : Motion.leave, value: holdsPhone)
            .opacity(holdsPhone ? 1 : 0)
            .motion(holdsPhone ? Motion.hover.delay(away ? 0 : Motion.badgeDelay) : Motion.leave, value: holdsPhone)
            .position(x: PairingMetrics.markCentre.x + half, y: PairingMetrics.markCentre.y + half)
            .accessibilityHidden(true)
    }

    private var away: Bool { pose == .away }

    // MARK: - Chips at the foot

    private var stageNote: some View {
        HStack(spacing: Space.sm) {
            Circle()
                .fill(pose == .away ? Theme.attention : Theme.addition)
                .frame(width: Space.sm, height: Space.sm)
            Text(pose == .away ? "Phone locked or out of reach" : "Phone connected")
                .font(Typography.label)
                .foregroundStyle(.primary)
                .contentTransition(.opacity)
        }
        .padding(.leading, Space.md + Space.xxs)
        .padding(.trailing, Space.lg)
        .frame(height: PairingMetrics.chipHeight)
        .background(Capsule().fill(Theme.card))
        .elevation(.onPicture)
        .motion(Motion.reveal, value: pose)
        .stageChip(shown: holdsPhone, delay: Motion.stageNoteDelay)
    }

    private var addressChip: some View {
        HStack(spacing: Space.xs) {
            Text(address ?? "")
                .font(Typography.data)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Button {
                guard let link else { return }
                Pasteboard.copy(link.absoluteString)
                copied = true
                onCopy()
                copyReset?.cancel()
                copyReset = Task {
                    try? await Task.sleep(for: CopyButton.confirmation)
                    guard !Task.isCancelled else { return }
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: Typography.Size.detail, weight: .semibold))
                    .foregroundStyle(copied ? Theme.addition : Color.secondary)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .frame(width: PairingMetrics.copyButton.width, height: PairingMetrics.copyButton.height)
                    .background(RoundedRectangle(cornerRadius: Radius.inset)
                        .fill(copyHover ? Theme.field : .clear))
                    .contentShape(RoundedRectangle(cornerRadius: Radius.inset))
            }
            .buttonStyle(.plain)
            .onPointerHover { copyHover = $0 }
            .motion(Motion.hover, value: copyHover)
            .accessibilityLabel(copied ? "Link copied" : "Copy the link")
        }
        .padding(.leading, Space.md + Space.xs - 1)
        .padding(.trailing, Space.xs + 1)
        .frame(height: PairingMetrics.chipHeight)
        .background(Capsule().fill(Theme.card))
        .elevation(.onPicture)
        .stageChip(shown: pose == .code, delay: Motion.codeChipDelay)
    }

    @State private var copyHover = false
}

private extension View {
    // A chip at the foot of the stage rises a few points into place once the stage has
    // settled, and drops away quickly when it is put away. It takes no clicks while hidden.
    func stageChip(shown: Bool, delay: TimeInterval) -> some View {
        modifier(StageChip(shown: shown, delay: delay))
    }
}

private struct StageChip: ViewModifier {
    let shown: Bool
    let delay: TimeInterval

    func body(content: Content) -> some View {
        content
            .offset(y: shown ? 0 : PairingMetrics.chipRise)
            .motion(shown ? Motion.arrive.delay(delay) : Motion.leave, value: shown)
            .opacity(shown ? 1 : 0)
            .motion(shown ? Motion.reveal.delay(delay) : Motion.leave, value: shown)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
            .frame(width: PairingMetrics.stage.width,
                   height: PairingMetrics.stage.height - PairingMetrics.chipInset,
                   alignment: .bottom)
    }
}

// A rounded square whose outline starts at the top left and runs clockwise, so a ring that
// draws itself, or shortens as time runs out, does so from the same corner every time.
struct StageRing: Shape {
    let corner: CGFloat

    func path(in rect: CGRect) -> Path { Path(Self.outline(in: rect, corner: corner)) }

    static func outline(in rect: CGRect, corner: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + corner, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.minX + corner, y: rect.minY), radius: corner)
        path.closeSubpath()
        return path
    }

    // The away ring is cut into short dashes, about forty of them round the mark.
    static func awayDash(side: CGFloat) -> [CGFloat] {
        let corner = PairingMetrics.haloCorner
        let length = 4 * (side - 2 * corner) + 2 * .pi * corner
        return [length * 0.022, length * 0.0335]
    }
}

// MARK: - The time ring

// The line round the code that shortens as the code's time runs out, and turns amber in
// its last minute. It runs for as long as half an hour, so Core Animation plays it as one
// long animation rather than SwiftUI redrawing it every second.
private struct TimeRing: NSViewRepresentable {
    let expiresAt: Date?
    let lifetime: TimeInterval

    func makeNSView(context: Context) -> TimeRingView { TimeRingView() }

    func updateNSView(_ view: TimeRingView, context: Context) {
        view.update(expiresAt: expiresAt, lifetime: lifetime,
                    track: Theme.paper.opacity(0.6).resolve(in: context.environment).cgColor,
                    live: Theme.addition.resolve(in: context.environment).cgColor,
                    low: Theme.attention.resolve(in: context.environment).cgColor)
    }
}

final class TimeRingView: LoopLayerView {
    // When the line turns amber, counted back from the end.
    static let lowTime: TimeInterval = 60

    private let track = CAShapeLayer()
    private let left = CAShapeLayer()
    private var expiresAt: Date?
    private var lifetime: TimeInterval = 1
    private var colours: (live: CGColor, low: CGColor)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        for ring in [track, left] {
            ring.fillColor = nil
            ring.lineWidth = PairingMetrics.ringLine
            ring.lineCap = .round
            layer?.addSublayer(ring)
        }
    }

    var strokeStart: CGFloat { left.strokeStart }

    func update(expiresAt: Date?, lifetime: TimeInterval, track trackColour: CGColor,
                live: CGColor, low: CGColor) {
        let moved = expiresAt != self.expiresAt || lifetime != self.lifetime
            || colours.map { $0.live != live || $0.low != low } ?? true
        self.expiresAt = expiresAt
        self.lifetime = max(lifetime, 1)
        colours = (live, low)
        LayerLoop.still { track.strokeColor = trackColour }
        if moved { restartLoops() }
    }

    override func layoutLayers() {
        let side = PairingMetrics.code + PairingMetrics.timeRingGap * 2
        let rect = CGRect(x: PairingMetrics.codeCentre.x - side / 2, y: PairingMetrics.codeCentre.y - side / 2,
                          width: side, height: side)
        let outline = StageRing.outline(in: rect, corner: PairingMetrics.timeRingCorner)
        for ring in [track, left] {
            ring.frame = bounds
            ring.path = outline
        }
    }

    // The ring is placed from the clock each time, so a window that was hidden for a while
    // shows the time that is really left when it comes back.
    override func restartLoops() {
        left.removeAllAnimations()
        guard let colours else { return }
        guard let expiresAt else {
            LayerLoop.still {
                left.strokeStart = 0
                left.strokeColor = colours.live
            }
            return
        }
        let remaining = max(0, expiresAt.timeIntervalSinceNow)
        let start = 1 - min(1, remaining / lifetime)
        LayerLoop.still {
            left.strokeStart = 1
            left.strokeColor = remaining > Self.lowTime ? colours.live : colours.low
        }
        guard remaining > 0 else { return }
        let shorten = CABasicAnimation(keyPath: "strokeStart")
        shorten.fromValue = start
        shorten.toValue = 1
        shorten.duration = remaining
        shorten.timingFunction = CAMediaTimingFunction(name: .linear)
        left.add(shorten, forKey: "left")
        if remaining > Self.lowTime {
            let turn = CAKeyframeAnimation(keyPath: "strokeColor")
            turn.values = [colours.live, colours.low]
            turn.keyTimes = [0, NSNumber(value: (remaining - Self.lowTime) / remaining), 1]
            turn.calculationMode = .discrete
            turn.duration = remaining
            turn.fillMode = .forwards
            turn.isRemovedOnCompletion = false
            left.add(turn, forKey: "low")
        }
    }
}

// MARK: - The drawing

// The code laid out for the stage: every dark square outside the three eyes, with the dot
// of the mark it leaves from and how long it waits before it goes.
struct CodeArtwork: Equatable {
    struct Square: Equatable {
        let row: Int
        let column: Int
        let parentRow: Int
        let parentColumn: Int
        let delay: CGFloat
        // Squares that leave from the mark's dark dot are dark from the start.
        let fromAccent: Bool
    }

    let side: Int
    let squares: [Square]

    // Where the mark's dots sit, as a share of its tile, in each direction.
    static let dotAt: [CGFloat] = AppMark.centres.map { ($0 - AppMark.margin) / (1 - AppMark.margin * 2) }

    init(_ matrix: QRMatrix) {
        side = matrix.side
        var squares: [Square] = []
        for row in 0..<matrix.side {
            for column in 0..<matrix.side where matrix.isDark(row: row, column: column)
                && !matrix.isInEye(row: row, column: column) {
                let parentRow = min(2, row * 3 / matrix.side)
                let parentColumn = min(2, column * 3 / matrix.side)
                let x = (CGFloat(column) + 0.5) / CGFloat(matrix.side)
                let y = (CGFloat(row) + 0.5) / CGFloat(matrix.side)
                let reach = hypot(x - Self.dotAt[parentColumn], y - Self.dotAt[parentRow])
                // A fixed scatter, so the wave plays the same every time.
                let scatter = CGFloat((row * 73 + column * 151) % 97) / 97
                squares.append(Square(row: row, column: column, parentRow: parentRow, parentColumn: parentColumn,
                                      delay: 0.1 + reach * 0.5 + scatter * 0.1,
                                      fromAccent: parentRow == 0 && parentColumn == 2))
            }
        }
        self.squares = squares
    }

    // One code is out at a time, so the last one laid out is all that is kept.
    @MainActor private static var cache: (url: URL, artwork: CodeArtwork)?

    @MainActor
    static func of(_ url: URL?) -> CodeArtwork? {
        guard let url else { return nil }
        if let cache, cache.url == url { return cache.artwork }
        guard let matrix = MobilePairingQRCode.matrix(for: url) else { return nil }
        let artwork = CodeArtwork(matrix)
        cache = (url, artwork)
        return artwork
    }

    // Draws the stage's mark at 0, the code at 1, and every frame between.
    @MainActor
    static func draw(_ t: CGFloat, artwork: CodeArtwork?, in context: inout GraphicsContext) {
        let grow = Ease.inOutCubic(clamp(t / 0.72))
        let size = lerp(PairingMetrics.mark, PairingMetrics.code, grow)
        let centre = CGPoint(x: lerp(PairingMetrics.markCentre.x, PairingMetrics.codeCentre.x, grow),
                             y: lerp(PairingMetrics.markCentre.y, PairingMetrics.codeCentre.y, grow))
        let tile = CGRect(x: centre.x - size / 2, y: centre.y - size / 2, width: size, height: size)
        let corner = lerp(PairingMetrics.markCorner, PairingMetrics.codeCorner, grow)
        let paper = Ease.smooth(t, from: 0.04, to: 0.46)
        let lifted = Elevation.lifted

        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(lifted.opacity), radius: lifted.radius, x: 0, y: lifted.y))
            layer.fill(Path(roundedRect: tile, cornerRadius: corner), with: .color(Ink.tile.mixed(with: Ink.paper, by: paper)))
        }
        if paper < 1 {
            context.stroke(Path(roundedRect: tile.insetBy(dx: 0.75, dy: 0.75), cornerRadius: corner),
                           with: .color(AppMark.edge.opacity(1 - paper)), lineWidth: 1.5)
        }

        let markAlpha = 1 - Ease.smooth(t, from: 0.02, to: 0.3)
        if markAlpha > 0 {
            for row in 0..<3 {
                for column in 0..<3 {
                    let accent = row == 0 && column == 2
                    let radius = size * (accent ? 0.09 : 0.059)
                    let dot = CGRect(x: tile.minX + dotAt[column] * size - radius,
                                     y: tile.minY + dotAt[row] * size - radius,
                                     width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: dot),
                                 with: .color((accent ? AppMark.accent : AppMark.dot).opacity(markAlpha)))
                }
            }
        }
        guard t > 0, let artwork else { return }

        let pad = size * (PairingMetrics.codePadding / PairingMetrics.code)
        let cell = (size - pad * 2) / CGFloat(artwork.side)
        for square in artwork.squares {
            let q = Ease.outCubic(clamp((t - square.delay) / 0.5))
            guard q > 0 else { continue }
            let from = CGPoint(x: tile.minX + dotAt[square.parentColumn] * size,
                               y: tile.minY + dotAt[square.parentRow] * size)
            let to = CGPoint(x: tile.minX + pad + (CGFloat(square.column) + 0.5) * cell,
                             y: tile.minY + pad + (CGFloat(square.row) + 0.5) * cell)
            let side = lerp(size * 0.07, cell * 0.86, q)
            let at = CGPoint(x: lerp(from.x, to.x, q), y: lerp(from.y, to.y, q))
            let ink = square.fromAccent ? Ink.ink.color : Ink.dot.mixed(with: Ink.ink, by: clamp(q * 1.6))
            context.fill(Path(roundedRect: CGRect(x: at.x - side / 2, y: at.y - side / 2, width: side, height: side),
                              cornerRadius: side * lerp(0.5, 0.26, q)),
                         with: .color(ink.opacity(clamp(q * 5))))
        }

        let eye = clamp((t - 0.5) / 0.42)
        guard eye > 0 else { return }
        let scale = lerp(0.55, 1, Ease.outBack(eye))
        let eyeInk = AppMark.accent.opacity(clamp(eye * 3))
        let side = artwork.side
        for (row, column) in [(0, 0), (0, side - 7), (side - 7, 0)] {
            let middle = CGPoint(x: tile.minX + pad + (CGFloat(column) + 3.5) * cell,
                                 y: tile.minY + pad + (CGFloat(row) + 3.5) * cell)
            let outer = 6 * cell * scale
            context.stroke(Path(roundedRect: CGRect(x: middle.x - outer / 2, y: middle.y - outer / 2,
                                                    width: outer, height: outer),
                                cornerRadius: 1.7 * cell * scale),
                           with: .color(eyeInk), lineWidth: cell * scale)
            let inner = 3 * cell * scale
            context.fill(Path(roundedRect: CGRect(x: middle.x - inner / 2, y: middle.y - inner / 2,
                                                  width: inner, height: inner),
                              cornerRadius: 0.85 * cell * scale),
                         with: .color(eyeInk))
        }
    }

    // The mark's own colours as plain components, so two can be mixed part way.
    @MainActor
    private enum Ink {
        static let tile = RGB(AppMark.tile)
        static let dot = RGB(AppMark.dot)
        static let ink = RGB(AppMark.accent)
        static let paper = RGB(Theme.paper)
    }

    private struct RGB {
        let red: Double, green: Double, blue: Double

        init(_ colour: Color) {
            let resolved = NSColor(colour).usingColorSpace(.sRGB) ?? .black
            red = resolved.redComponent
            green = resolved.greenComponent
            blue = resolved.blueComponent
        }

        init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        func mixed(with other: RGB, by share: CGFloat) -> Color {
            let t = Double(share)
            return Color(.sRGB, red: red + (other.red - red) * t, green: green + (other.green - green) * t,
                         blue: blue + (other.blue - blue) * t)
        }

        var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
    }
}

private func lerp(_ from: CGFloat, _ to: CGFloat, _ t: CGFloat) -> CGFloat { from + (to - from) * t }
private func clamp(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }

private enum Ease {
    static func inOutCubic(_ t: CGFloat) -> CGFloat {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    static func outCubic(_ t: CGFloat) -> CGFloat { 1 - pow(1 - t, 3) }

    static func outBack(_ t: CGFloat) -> CGFloat {
        let c: CGFloat = 1.4
        return 1 + (c + 1) * pow(t - 1, 3) + c * pow(t - 1, 2)
    }

    static func smooth(_ t: CGFloat, from: CGFloat, to: CGFloat) -> CGFloat {
        let x = clamp((t - from) / (to - from))
        return x * x * (3 - 2 * x)
    }
}
