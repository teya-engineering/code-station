import AppKit
import SwiftUI
import UniformTypeIdentifiers
import StationCore

// Carries a setup to another Mac. A backup replaces files the running app holds open, so
// an import is set aside and only applied when the app next opens.
struct BackupSection: View {
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.settingsNote) private var settingsNote

    @State private var backup: AppBackup?
    @State private var backupChosen: Set<AppBackup.Part> = []
    @State private var failure: String?
    @State private var pendingBackup: AppBackup?

    var body: some View {
        ChoiceBlock("BACKUP",
                    note: "A backup carries your preferences, bots, shortcuts, requests and project list to another Mac. Nothing changes until you choose what to bring in. Sessions, history and secrets never travel in a backup, so sign in again after a move.") {
            SettingsCard {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.md) {
                        ActionButton(title: "Export backup…", tone: .outlined,
                                     icon: "square.and.arrow.up", action: exportBackup)
                        ActionButton(title: "Import backup…", tone: .outlined,
                                     icon: "square.and.arrow.down", action: chooseImport)
                        Spacer(minLength: 0)
                    }
                    if let pendingBackup {
                        pendingImport(pendingBackup).transition(.fadeIn)
                    } else if let backup {
                        backupPreview(backup).transition(.fadeIn)
                    }
                    if let failure { SourceFailure(failure).transition(.fadeIn) }
                }
                .padding(Space.lg)
                .smoothlyResizes(when: [backup?.createdAt.description,
                                        pendingBackup?.createdAt.description, failure])
            }
        }
        .onAppear { pendingBackup = AppBackup.pending() }
    }

    private func backupPreview(_ backup: AppBackup) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Divider().overlay(Theme.border)
            HStack(alignment: .top, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Backup from \(backup.createdAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(Typography.body.weight(.semibold))
                    Text("\(backupChosen.count) of \(backup.parts.count) parts will be imported.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                ActionButton(title: "Import and restart", action: { confirmImport(backup) })
                    .disabled(backupChosen.isEmpty)
            }

            ForEach(backup.parts) { part in
                Toggle(isOn: binding(for: part)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(part.title).font(Typography.detail.weight(.medium))
                        Text(backup.detail(for: part))
                            .font(Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.appCheckbox)
            }
        }
        .sourceResult(Theme.addition)
    }

    private func pendingImport(_ pending: AppBackup) -> some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(Theme.addition)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Import waiting for a restart")
                    .font(Typography.body.weight(.semibold))
                Text("\(pending.parts.map(\.title).joined(separator: ", ")) will be applied the next time Code Station opens.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            ActionButton(title: "Cancel import", tone: .sunken, height: ControlHeight.md, size: Typography.Size.detail) {
                AppBackup.cancelPending()
                pendingBackup = nil
            }
            ActionButton(title: "Restart now", height: ControlHeight.md, size: Typography.Size.detail, action: restart)
        }
        .sourceResult(Theme.addition)
    }

    private func binding(for part: AppBackup.Part) -> Binding<Bool> {
        Binding(get: { backupChosen.contains(part) },
                set: { selected in
                    if selected { backupChosen.insert(part) } else { backupChosen.remove(part) }
                })
    }

    private func exportBackup() {
        guard let url = FilePicker.saveFile(
            suggestedName: "Code Station backup \(Date.now.formatted(.iso8601.year().month().day())).json",
            prompt: "Export",
            message: "Save a backup to import on another Mac.",
            types: [.json]) else { return }
        do {
            try AppBackup.make().encoded().write(to: url, options: .atomic)
            failure = nil
            settingsNote("Backup saved", "checkmark")
        } catch {
            failure = "The backup could not be saved: \(error.localizedDescription)"
        }
    }

    private func chooseImport() {
        guard let url = FilePicker.chooseFile(prompt: "Load",
                                              message: "Choose a Code Station backup.",
                                              types: [.json]) else { return }
        do {
            let loaded = try AppBackup.read(url)
            backup = loaded
            backupChosen = Set(loaded.parts)
            failure = nil
        } catch {
            backup = nil
            failure = error.localizedDescription
        }
    }

    private func confirmImport(_ backup: AppBackup) {
        let chosen = backup.parts.filter(backupChosen.contains)
        var rows = chosen.map { part in
            Dialog.Impact.Row(title: part.title,
                              detail: part.replaces
                                ? "What is on this Mac is replaced by the backup."
                                : "Added beside the ones already here.",
                              kept: !part.replaces)
        }
        rows.append(.init(title: "Sessions, history and secrets",
                          detail: "Not touched.", kept: true))
        dialogs.show(.impact("Import this backup?",
                             message: "Code Station restarts to finish the import.",
                             rows: rows,
                             warning: chosen.contains(where: \.replaces)
                                ? "Replaced settings cannot be restored." : nil,
                             action: "Import and restart") {
            do {
                try AppBackup.stage(backup.keeping(Set(chosen)))
                self.backup = nil
                restart()
            } catch {
                failure = "The import could not be prepared: \(error.localizedDescription)"
            }
        })
    }

    // Quitting can still be turned down, for example while sessions are running. The
    // import then stays set aside and is applied whenever the app next opens.
    private func restart() {
        pendingBackup = AppBackup.pending()
        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" {
            try? AppUpdateInstall.relaunchAfterExit(bundle)
        }
        NSApp.terminate(nil)
    }
}
