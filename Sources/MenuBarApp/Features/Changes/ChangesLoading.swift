import SwiftUI
import StationCore

struct ChangesProgressLabel: View {
    let title: String
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.sm) {
            if reduceMotion {
                Image(systemName: "hourglass").frame(width: 11, height: 11).accessibilityHidden(true)
            }
            else {
                BreathingCircle(colour: Theme.accent, restingOpacity: 0.35, fullOpacity: 1)
                    .frame(width: 7, height: 7)
                    .frame(width: 11, height: 11)
            }
            if !compact { Text(title).contentTransition(.opacity) }
        }
        .font(Typography.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

// The frame is present immediately; placeholders appear only if the read takes long
// enough to notice. A cached result never flashes a skeleton.
struct ChangesLoadingPlaceholder: View {
    let title: String
    var rows = 3
    @State private var visible = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            ChangesProgressLabel(title: title)
            ForEach(0..<rows, id: \.self) { index in
                VStack(alignment: .leading, spacing: Space.md) {
                    GhostBar(step: index).frame(maxWidth: index.isMultiple(of: 2) ? .infinity : LoadingMetrics.sentence)
                    GhostBar(width: LoadingMetrics.label, height: LoadingMetrics.softLine, soft: true, step: index)
                }
            }
        }
        .foregroundStyle(Theme.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(visible ? 1 : 0)
        .motion(Motion.reveal, value: visible)
        .task {
            do { try await Task.sleep(for: .seconds(Motion.waitNoticed)) } catch { return }
            visible = true
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

struct ChangesSuccessMark: View {
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Checkmark().trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .frame(width: 15, height: 15)
            .motion(Motion.draw, value: drawn)
            .onAppear { drawn = true }
            .accessibilityHidden(true)
    }

    private struct Checkmark: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.width * 0.12, y: rect.height * 0.52))
                path.addLine(to: CGPoint(x: rect.width * 0.4, y: rect.height * 0.8))
                path.addLine(to: CGPoint(x: rect.width * 0.9, y: rect.height * 0.2))
            }
        }
    }
}

// What a read is doing, said where the sync words will sit once it lands. A read that
// runs long also counts its seconds, so a slow repository does not look stuck.
struct ChangesStageLabel: View {
    let title: String
    // When the read began.
    let since: Date?
    var compact = false
    @State private var seconds: Int?

    var body: some View {
        HStack(spacing: Space.sm) {
            ChangesProgressLabel(title: title, compact: compact)
            if let seconds, !compact {
                Text("\(seconds)s")
                    .font(Typography.data.monospacedDigit()).foregroundStyle(.tertiary)
                    .contentTransition(.numericText())
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .lineLimit(1)
        .motion(Motion.reveal, value: title)
        .motion(Motion.control, value: seconds)
        .task(id: since) {
            seconds = nil
            guard let since else { return }
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(since)
                if elapsed >= Motion.waitSlow { seconds = Int(elapsed) }
                let next = max(Motion.waitSlow, elapsed.rounded(.down) + 1)
                do { try await Task.sleep(for: .seconds(next - elapsed)) } catch { return }
            }
        }
    }
}

// One line in the pane once a read has run long, saying what is still going on.
struct ChangesSlowNote: View {
    let title: String
    let since: Date?
    @State private var shown = false

    var body: some View {
        ZStack(alignment: .leading) {
            if shown {
                ChangesProgressLabel(title: title).foregroundStyle(.secondary)
                    .padding(.bottom, Space.lg)
                    .transition(.fold)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(Motion.reveal, value: shown)
        .task(id: since) {
            shown = false
            guard let since else { return }
            let left = Motion.waitSlow - Date().timeIntervalSince(since)
            if left > 0 {
                do { try await Task.sleep(for: .seconds(left)) } catch { return }
            }
            shown = true
        }
    }
}

// The rule under the header band while a read is under way: a comet runs along it, and
// when the read lands the rule draws full and lets go. Under Reduce Motion the rule is
// lit and still while reading, and simply goes out.
struct ChangesReadRule: View {
    let reading: Bool
    @State private var landings = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if reading {
                CometLine(colour: Theme.accent).transition(.opacity)
            } else if landings > 0, !reduceMotion {
                LandedLine(colour: Theme.accent).id(landings)
            }
        }
        .frame(height: LoadingMetrics.rule)
        .motion(Motion.reveal, value: reading)
        .onChange(of: reading) { _, reading in
            if !reading { landings += 1 }
        }
    }
}

// The branch control and the compare choices before the branch is known.
struct ChangesHeaderGhost: View {
    var compact = false

    var body: some View {
        HStack(spacing: Space.md) {
            GhostBar(width: LoadingMetrics.name + LoadingMetrics.word, height: ControlHeight.lg,
                     cornerRadius: Radius.control)
            if !compact {
                GhostBar(width: LoadingMetrics.word, height: LoadingMetrics.softLine, soft: true, step: 1)
                GhostBar(width: LoadingMetrics.word, height: ControlHeight.md, step: 2, cornerRadius: Radius.control)
                GhostBar(width: LoadingMetrics.label, height: ControlHeight.md, step: 3, cornerRadius: Radius.control)
            }
        }
    }
}

// Two sections of one file each, under a project whose files are still being read. They
// sit where the first rows will land.
struct ChangesNavigatorGhost: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            ForEach(0..<2, id: \.self) { index in
                GhostBar(width: LoadingMetrics.word, height: LoadingMetrics.softLine, soft: true, step: index * 2)
                    .padding(.horizontal, Space.md).padding(.vertical, Space.md)
                HStack(spacing: Space.md) {
                    GhostBar(width: ControlHeight.xs, height: ControlHeight.xs, step: index * 2 + 1)
                    VStack(alignment: .leading, spacing: Space.sm) {
                        GhostBar(width: LoadingMetrics.name, step: index * 2 + 1)
                        GhostBar(width: LoadingMetrics.label, height: LoadingMetrics.softLine, soft: true,
                                 step: index * 2 + 1)
                    }
                    Spacer(minLength: 0)
                    GhostBar(width: LoadingMetrics.figure, height: LoadingMetrics.softLine, soft: true,
                             step: index * 2 + 1)
                }
                .padding(.horizontal, Space.md).padding(.vertical, Space.sm)
            }
        }
        .accessibilityHidden(true)
    }
}

// Commits under a project whose log is still being read.
struct ChangesHistoryGhost: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            ForEach(0..<3, id: \.self) { index in
                HStack(spacing: Space.md) {
                    GhostBar(step: index)
                    GhostBar(width: LoadingMetrics.gutter, height: LoadingMetrics.softLine, soft: true, step: index)
                }
                .padding(.leading, Space.xxl).padding(.trailing, Space.md)
                .frame(height: ControlHeight.md)
            }
        }
        .accessibilityHidden(true)
    }
}

// The name of a file and its controls before any file is known.
struct ChangesTitleGhost: View {
    var body: some View {
        HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.sm) {
                GhostBar(width: LoadingMetrics.label)
                GhostBar(width: LoadingMetrics.sentence, height: LoadingMetrics.softLine, soft: true, step: 1)
            }
            Spacer(minLength: 0)
            GhostBar(width: LoadingMetrics.figure, height: LoadingMetrics.softLine, soft: true, step: 2)
            GhostBar(width: LoadingMetrics.label, height: ControlHeight.md, step: 3, cornerRadius: Radius.control)
        }
        .accessibilityHidden(true)
    }
}

// The lines of a diff that is still being read: two line numbers and a line of code,
// with the ragged right edge code has.
struct ChangesDiffGhost: View {
    // How much of the pane each line of code fills. Zero is a blank line.
    private static let shares: [CGFloat] = [0, 0.62, 0.48, 0.04, 0.66, 0.61, 0.7, 0.22, 0.18, 0.12, 0.34, 0.37, 0.25,
                                            0.3, 0.08, 0.4, 0.39, 0.78, 0.79, 0.33, 0.3, 0.06, 0.02, 0, 0.24]

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: Space.md) {
                ForEach(Array(Self.shares.enumerated()), id: \.offset) { index, share in
                    HStack(spacing: Space.xl) {
                        GhostBar(width: LoadingMetrics.gutter, height: LoadingMetrics.softLine, soft: true, step: index)
                        GhostBar(width: LoadingMetrics.gutter, height: LoadingMetrics.softLine, soft: true, step: index)
                        if share > 0 {
                            GhostBar(width: geometry.size.width * share, step: index)
                                .padding(.leading, Space.xxl)
                        }
                    }
                    .frame(height: LoadingMetrics.line)
                }
            }
            .padding(.leading, Space.xl).padding(.top, Space.md)
        }
        .clipped()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}
