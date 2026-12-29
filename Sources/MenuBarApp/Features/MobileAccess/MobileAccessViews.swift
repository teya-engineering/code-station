import SwiftUI
import StationCore

// The desktop side of mobile access: the button that hands out the code and the dialog
// that shows it.

// The dialog behind the Home phone pill, kept apart from it so the pills on the Home map
// open the same thing.
@MainActor
enum MobilePairing {
    static func open(dialogs: DialogPresenter) {
        dialogs.show(Dialog(
            title: "Use Code Station on your phone",
            content: AnyView(MobilePairingDialog()),
            actions: [],
            width: PairingMetrics.dialogWidth,
            framesItself: true,
            cornerRadius: Radius.floating))
    }
}

// How far along a phone link is. Green is kept for a phone that is really on the other
// end. A code that is out but not picked up yet, or a phone that has dropped off it, is
// amber news, not a live link.
enum PhoneLink: Equatable {
    case none
    case waiting
    case connected
    case away

    static func of(_ share: MobileShare?) -> PhoneLink {
        guard let share else { return .none }
        if share.isConnected { return .connected }
        return share.isAway ? .away : .waiting
    }

    static func of(shared: Bool, connected: Bool) -> PhoneLink {
        if connected { return .connected }
        return shared ? .waiting : .none
    }

    // The words the pill shows. The pairing does not say what the phone is called, so it
    // is named as a phone.
    var word: String? {
        switch self {
        case .none: nil
        case .waiting: "Waiting for phone"
        case .connected: "Phone connected"
        case .away: "Phone away"
        }
    }

    var tint: Color {
        switch self {
        case .none: .secondary
        case .waiting, .away: Theme.attentionText
        case .connected: Theme.addition
        }
    }

    var fill: Color? {
        switch self {
        case .none: nil
        case .waiting, .away: Theme.attentionWash
        case .connected: HeaderRailState.live.seat
        }
    }

    // A code still counting down shows its time beside the words.
    var counts: Bool { self == .waiting || self == .away }
}

// The phone pill on the Home header, the one place a code is handed out. The code reaches
// the whole app, so a phone is either in on everything or on nothing.
struct MobileAccessButton: View {
    @Environment(MobileAccessController.self) private var mobileAccess
    @Environment(DialogPresenter.self) private var dialogs

    var body: some View {
        let link = PhoneLink.of(mobileAccess.share)
        PhonePill(link: link,
                  expiresAt: link.counts ? mobileAccess.expiresAt : nil,
                  label: link.word ?? "Open Code Station on a phone") {
            MobilePairing.open(dialogs: dialogs)
        }
    }
}

// A bordered pill that says "Open on phone" while nothing is shared, and lets a peek card
// explain what that means. Once a code is out it fills amber, says it is waiting and how
// long the code has left, and once a phone joins it turns green with a slow ring around
// its light. A phone that drops off goes back to amber and counts down again.
private struct PhonePill: View {
    let link: PhoneLink
    let expiresAt: Date?
    let label: String
    let action: () -> Void

    @State private var hovering = false
    @State private var anchor = FrameAnchor()
    @FocusState private var focused: Bool

    static let offer = "Open on phone"

    var body: some View {
        let offering = link == .none
        return Button(action: action) {
            HStack(spacing: Space.md) {
                lead
                Text(link.word ?? Self.offer)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                if let expiresAt {
                    // Room for the clock, which is drawn over the pill rather than in it:
                    // the label is scaled under the pointer, and the clock is an AppKit view
                    // that cannot be laid out under a scale.
                    Text(TickingReading<Text>.shape(of: PairingClock.text(expiresAt.timeIntervalSinceNow)))
                        .font(Typography.body.weight(.medium))
                        .monospacedDigit()
                        .hidden()
                }
            }
            .foregroundStyle(offering ? Theme.accent : link.tint)
            .padding(.leading, offering ? 11 : 12)
            .padding(.trailing, Space.lg)
            .frame(height: 32)
            .background(Capsule().fill(link.fill ?? Theme.card))
            .overlay {
                if offering {
                    Capsule().stroke(lit ? Theme.accent.opacity(0.4) : Theme.settingsBorder)
                }
            }
            .shadow(color: Theme.accent.opacity(offering && lit ? 0.1 : 0), radius: 5, y: 3)
            .contentShape(Capsule())
            // Lifted inside the label, since the button carries an AppKit tooltip that
            // cannot be laid out under a scale.
            .hoverLift(hovering)
        }
        .buttonStyle(PressablePill())
        .overlay(alignment: .trailing) {
            if let expiresAt {
                TickingReading(since: expiresAt, reading: PairingClock.reading(until: expiresAt)) { clock in
                    Text(clock)
                        .font(Typography.body.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(link.tint.opacity(0.8))
                }
                .padding(.trailing, Space.lg)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .focused($focused)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: lit)
        .motion(HeaderMotion.slide, value: link)
        .appTooltip(delay: .zero, isFocused: focused && offering) {
            if offering {
                Tooltip(title: "", hanging: Tooltip.Hanging(
                    width: PhonePeek.width,
                    edges: peekEdges,
                    content: AnyView(PhonePeek())))
            } else {
                Tooltip(title: label, subtitle: "Show the code or stop sharing")
            }
        }
        .background(FrameAnchorView(anchor: anchor))
        .accessibilityLabel(label)
        .accessibilityValue(accessibilityValue)
    }

    private var lit: Bool { hovering || focused }

    private var accessibilityValue: String {
        guard let expiresAt else { return link.word ?? "Not shared" }
        return "The code ends in \(PairingClock.text(expiresAt.timeIntervalSinceNow))"
    }

    @ViewBuilder
    private var lead: some View {
        switch link {
        case .none:
            Image(systemName: "qrcode")
                .font(Typography.body.weight(.semibold))
        case .waiting, .away:
            Breathing(period: Breath.slowPeriod, depth: Breath.deep) {
                Circle()
                    .fill(Theme.attention)
                    .frame(width: 6, height: 6)
            }
        case .connected:
            PulsingDot(colour: Theme.addition, size: 6)
        }
    }

    // The pill sits at the right edge of the header, so its card lines up with the pill's
    // right side rather than hanging past the window.
    private var peekEdges: ClosedRange<CGFloat> {
        guard let frame = anchor.frame() else { return 0...PhonePeek.width }
        return (frame.maxX - PhonePeek.width)...frame.maxX
    }
}

// Pressing the pill gives a little under the pointer. The scale is on the label, never on
// the button, since the button carries AppKit-backed hover and tooltip views.
private struct PressablePill: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .motion(Motion.hover, value: configuration.isPressed)
    }
}

// What the Home phone pill offers, shown before anything is shared. The code is only a
// picture of one, blurred, since no code exists until sharing starts.
private struct PhonePeek: View {
    static let width: CGFloat = 280
    static let title = "Use Code Station on your phone"
    static let message = "Check on your sessions and answer them while you're away."

    var body: some View {
        HStack(spacing: Space.lg) {
            Group {
                if let url = URL(string: "https://code-station.invalid/m"),
                   let image = MobilePairingQRCode.image(for: url) {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .blur(radius: 1.6)
                        .opacity(0.6)
                }
            }
            .frame(width: 60, height: 60)
            .padding(Space.sm)
            .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.paper))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(Theme.border))
            .clipShape(RoundedRectangle(cornerRadius: Radius.control))
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(Self.title)
                    .font(Typography.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(Self.message)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Space.lg)
    }
}
