import SwiftUI
import StationCore

// The notices pinned on the board, held above the feed so they stay in sight while the
// posts scroll under them. Each says who pinned it and whether that member still has a
// turn running, since a claim on a test run from a member that stopped is stale. The
// person can take any notice down, the way the coordinator can.
struct SwarmNotices: View {
    let notices: [Swarm.Notice]
    let faces: [String: SwarmFace]
    let isWorking: (String) -> Bool
    let takeDown: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionRule(title: "Pinned") {
                Text("\(notices.count)")
                    .font(Typography.micro)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(notices.count)))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(notices) { notice in
                        SwarmNoticeRow(notice: notice, face: faces[notice.from], working: isWorking(notice.from),
                                       takeDown: { takeDown(notice.number) })
                            .transition(.fold)
                    }
                }
            }
            .scrollCap(ScrollCap.short)
        }
        .padding(.horizontal, Space.lg)
        .padding(.top, Space.md)
        .padding(.bottom, Space.md)
        .background(Theme.background)
        .overlay(alignment: .bottom) { Hairline(Theme.border) }
        .motion(Motion.reveal, value: notices.map(\.number))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pinned notices")
        .accessibilityIdentifier("swarm-notices")
    }
}

struct SwarmNoticeRow: View {
    let notice: Swarm.Notice
    let face: SwarmFace?
    let working: Bool
    let takeDown: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            if let face {
                BobbleHead(image: face.image, colour: face.colour, role: face.role,
                           width: SwarmMetrics.tuckedHead)
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.sm) {
                    Text("@\(notice.from)").font(Typography.label).lineLimit(1)
                    // Said in words, so a stale claim never rests on a colour alone.
                    Text(working ? "Working" : "Not working")
                        .font(Typography.caption)
                        .foregroundStyle(working ? Theme.accent : Theme.secondaryTextOnWash)
                        .contentTransition(.opacity)
                        .fixedSize()
                    if notice.untilTurnEnds {
                        MonoChip(text: "THIS TURN")
                            .fixedSize()
                            .appTooltip("Comes down by itself when @\(notice.from)'s turn ends")
                    }
                    Spacer(minLength: Space.sm)
                    Text("#\(notice.number)").font(Typography.data).foregroundStyle(.tertiary).fixedSize()
                    Text(notice.date, format: .dateTime.hour().minute())
                        .font(Typography.data).foregroundStyle(.tertiary).fixedSize()
                }
                Text(notice.text)
                    .font(Typography.body)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            GlyphButton(icon: "pin.slash", side: ControlHeight.xs, action: takeDown)
                .appTooltip("Take the notice down")
                .accessibilityLabel("Take down notice \(notice.number)")
                .accessibilityIdentifier("swarm-notice-unpin-\(notice.number)")
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Theme.sunken, in: RoundedRectangle(cornerRadius: Radius.control))
        .hoverFill()
        .motion(Motion.control, value: working)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Notice \(notice.number) from @\(notice.from), \(working ? "working" : "not working")")
        .accessibilityIdentifier("swarm-notice-\(notice.number)")
    }
}
