import AppKit
import Foundation
import SwiftUI
import StationCore

// The three answers a person has to a suggestion, named so that a key and a button can
// ask for the same one. The composer only offers them while a suggestion is on screen,
// so with nothing to answer each key keeps the meaning it has everywhere else.
enum SuggestionKey {
    case edit
    case send
    case cancel
}

// The prediction sits above the composer rather than inside it: the field still holds
// whatever was half-written, and the suggestion is an offer with three named answers
// rather than one unlabelled click.
struct PromptSuggestionStrip: View {
    let suggestion: String
    // With something already typed there is nothing to send. The suggestion can only join
    // the end of the draft, so the pill that would have started a turn is replaced rather
    // than left where a stray click sends over words that are not finished.
    let hasDraft: Bool
    let edit: () -> Void
    let send: () -> Void
    let dismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private let pillHeight: CGFloat = 26

    var body: some View {
        HStack(spacing: Space.md) {
            // The widest target does the safest thing, so a mis-click reaches the composer
            // rather than starting a turn. Everything left of the pills is one target,
            // label and gap included, since a reader aiming at the row means the offer.
            Button(action: edit) {
                HStack(spacing: Space.md) {
                    HStack(spacing: Space.sm) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(Typography.micro)
                        Text("SUGGESTED")
                            .font(Typography.caption.weight(.semibold))
                            .kerning(1.2)
                    }
                    .foregroundStyle(Theme.accent)

                    Text(suggestion)
                        .font(Typography.body)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(.primary)
                }
                // A minimum matching the pills beside it, so the target covers the row
                // without the card growing to whatever height the composer offers.
                .frame(maxWidth: .infinity, minHeight: pillHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverFill(cornerRadius: Radius.control)
            .appTooltip("Put this in the composer to change before sending")
            .accessibilityHidden(true)

            ActionButton(title: "Edit", tone: .outlined, height: pillHeight, size: Typography.Size.detail,
                         shortcut: "⇥", action: edit)
                .appTooltip("Put this in the composer to change before sending")
                .accessibilityLabel("Edit the suggested prompt: \(suggestion)")

            if hasDraft {
                ActionButton(title: "Append", tone: .outlined, height: pillHeight, size: Typography.Size.detail,
                             action: edit)
                    .appTooltip("Add this to the end of what you have typed")
                    .accessibilityLabel("Append the suggested prompt to the draft: \(suggestion)")
            } else {
                ActionButton(title: "Send", tone: .green, height: pillHeight, size: Typography.Size.detail,
                             shortcut: "⌘⏎", action: send)
                    .appTooltip("Send this as the next turn")
                    .accessibilityLabel("Send the suggested prompt: \(suggestion)")
            }

            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(Font.system(size: Typography.Size.micro, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(Space.xxs)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverLift(amount: Motion.smallLift)
            .appTooltip("Cancel this suggestion")
            .accessibilityLabel("Cancel the suggested prompt")
        }
        .padding(.leading, Space.lg)
        .padding(.trailing, Space.md)
        .padding(.vertical, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A card rather than a field, so the row reads as an offer sitting on the pane
        // instead of as a second place to type.
        .surface(Theme.card, cornerRadius: Radius.card, border: Theme.border)
        .opacity(shown ? 1 : 0)
        // Under Reduce Motion the row only fades in, it does not rise.
        .offset(y: shown || reduceMotion ? 0 : 5)
        .onAppear {
            announce()
            withAnimation(Motion.reveal) { shown = true }
        }
    }

    // Read out once as the row arrives. Saying it again on every hover would make an
    // offer noisier than the turn it is offering.
    private func announce() {
        guard let window = NSApp?.keyWindow else { return }
        VoiceOver.announce("Suggested next prompt: \(suggestion)", priority: .low, from: window)
    }
}
