import SwiftUI
import StationCore

// A shared file comes from a Git repository or a JSON file on this Mac. Pills pick the
// source, and only the chosen one is shown.
struct SourcePicker: View {
    private enum Source { case repository, file }

    @Binding var repositoryURL: String
    let placeholder: String
    let fileButton: String
    let isLoading: Bool
    let loadRepository: () -> Void
    let chooseFile: () -> Void
    let repositoryButton: String
    let repositoryHelp: String
    let localFileHelp: String
    let repositoryChoice: String
    let fileChoice: String
    var onSourceChange: () -> Void = {}

    @State private var source = Source.repository
    @State private var showsRepositoryHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.sm) {
                ChoicePill(title: repositoryChoice, selected: source == .repository,
                           enabled: !isLoading) { source = .repository; onSourceChange() }
                    .accessibilityAddTraits(source == .repository ? [.isSelected] : [])
                ChoicePill(title: fileChoice, selected: source == .file,
                           enabled: !isLoading) { source = .file; onSourceChange() }
                    .accessibilityAddTraits(source == .file ? [.isSelected] : [])
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Source")

            if source == .repository {
                Text("Repository URL").font(Typography.caption.weight(.semibold))
                HStack(spacing: Space.md) {
                    repositoryField
                    ActionButton(title: isLoading ? "Loading…" : repositoryButton,
                                 tone: .outlined, action: loadRepository)
                        .disabled(isLoading || repositoryURL.isBlank)
                }
                InlineLink(title: showsRepositoryHelp
                           ? "Hide repository details" : "What should the repository contain?",
                           size: Typography.Size.caption) { showsRepositoryHelp.toggle() }
                    .accessibilityValue(showsRepositoryHelp ? "Expanded" : "Collapsed")
                if showsRepositoryHelp {
                    Text(repositoryHelp)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: Space.lg) {
                    ActionButton(title: fileButton, tone: .outlined, icon: "folder",
                                 action: chooseFile)
                        .disabled(isLoading)
                    Text(localFileHelp)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var repositoryField: some View {
        TextField(placeholder, text: $repositoryURL)
            .textFieldStyle(.plain)
            .font(Typography.code)
            .padding(.horizontal, Space.md)
            .frame(height: ControlHeight.lg)
            .fieldSurface()
            .accessibilityLabel("Repository URL")
            .disabled(isLoading)
            .onSubmit {
                guard !isLoading, !repositoryURL.isBlank else { return }
                loadRepository()
            }
    }
}

// What a load came back with. A file that read sits on green with its name and what it
// holds; one that did not sits on red with the reason.
struct SourceLoaded: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.addition)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .font(Typography.body.weight(.semibold))
                Text(detail)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sourceResult(Theme.addition)
    }
}

struct SourceFailure: View {
    let message: String
    let lineLimit: Int?

    init(_ message: String, lineLimit: Int? = 5) {
        self.message = message
        self.lineLimit = lineLimit
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.deletion)
            Text(message)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(lineLimit)
        }
        .sourceResult(Theme.deletion)
    }
}

extension View {
    // The tinted card a load result sits on, in the colour that says how it went.
    func sourceResult(_ tint: Color) -> some View {
        padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(tint.opacity(0.08), cornerRadius: Radius.card, border: tint.opacity(0.28))
    }
}
