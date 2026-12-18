import SwiftUI
import StationCore

struct SiteConfigurationEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let section: SiteConfigurationForm.Section
    let onSave: (SiteDefaults) -> Void

    @State private var draft: SiteDefaults
    @State private var saved: SiteDefaults
    @State private var failure: String?
    @State private var showsWhy = false

    init(section: SiteConfigurationForm.Section,
         defaults: SiteDefaults,
         onSave: @escaping (SiteDefaults) -> Void) {
        self.section = section
        self.onSave = onSave
        var prepared = defaults
        if section == .environments, prepared.environments == nil {
            prepared.environments = defaults.deployEnvironments
        }
        _draft = State(initialValue: prepared)
        _saved = State(initialValue: prepared)
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(name: editorTitle, icon: section.aspect.icon) {
                WhyButton(label: "What this sets", isOpen: $showsWhy) {
                    Text(editorNote)
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Space.pane)
            .headerBand()
            .zIndex(1)

            ScrollView {
                editor
                    .padding(Space.pane)
            }
            .frame(maxHeight: 560)

            SheetFooter(primary: SheetAction(title: "Save", enabled: draft != saved,
                                             shortcut: KeyboardShortcut("s", modifiers: .command),
                                             action: save),
                        dismiss: sheetDismissal(puttingAway: $showsWhy) { dismiss() }) {
                if let failure {
                    Text(failure)
                        .font(Typography.caption)
                        .foregroundStyle(Theme.deletion)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(draft == saved
                         ? "Changes are written to the current configuration file."
                         : "Unsaved changes. Cancel leaves without keeping them.")
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 660)
        .background(Theme.background)
    }

    private var editorTitle: String {
        section == .apiAccess ? "Configure shared API defaults" : "Configure \(section.aspect.title)"
    }

    private var editorNote: String {
        switch section {
        case .environments:
            "Name the deployments used by Dispatch, server tags, and troubleshooting. The name is what {{env}} resolves to."
        case .apiAccess:
            "Set the sign-in provider used as the starting point for every environment. Secrets stay in the Keychain."
        }
    }

    @ViewBuilder private var editor: some View {
        switch section {
        case .environments: environmentsEditor
        case .apiAccess: apiAccessEditor
        }
    }

    private var environmentsEditor: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            ForEach(Array((draft.environments ?? []).indices), id: \.self) { index in
                let environment = Binding(
                    get: { draft.environments?[index] ?? SiteDefaults.Environment(name: "") },
                    set: { draft.environments?[index] = $0 })
                editorCard {
                    HStack(alignment: .top, spacing: Space.md) {
                        SiteConfigurationField(caption: "NAME / {{env}}",
                                               placeholder: "production",
                                               text: environment.name)
                        SiteConfigurationField(caption: "LABEL",
                                               placeholder: "Production",
                                               text: optional(environment.title))
                        removeButton { draft.environments?.remove(at: index) }
                    }
                    Toggle("Treat as a live environment",
                           isOn: optionalBool(environment.danger))
                        .toggleStyle(.appCheckbox)
                        .font(Typography.detail)
                }
                .transition(.fold)
            }
            ActionButton(title: "Add environment", tone: .outlined, icon: "plus") {
                draft.environments?.append(SiteDefaults.Environment(name: "", title: ""))
            }
        }
        .smoothlyResizes(when: draft.environments?.count)
    }

    private var apiAccessEditor: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            editorCard {
                Toggle("Configure a shared sign-in provider", isOn: oauthEnabled)
                    .toggleStyle(.appSwitch)
                    .font(Typography.body.weight(.semibold))
                if oauthEnabled.wrappedValue {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        OptionMenu(caption: "GRANT TYPE",
                                   value: oauthGrant.wrappedValue.label,
                                   options: GrantType.allCases.map { grant in
                                       (grant.label, grant == oauthGrant.wrappedValue,
                                        { oauthGrant.wrappedValue = grant })
                                   })
                        if oauthGrant.wrappedValue.usesBrowser {
                            SiteConfigurationField(caption: "AUTH URL",
                                                   placeholder: "https://id.example/oauth/authorize",
                                                   text: oauthText(\.authURL))
                                .transition(.fadeIn)
                        }
                        SiteConfigurationField(caption: "ACCESS TOKEN URL",
                                               placeholder: "https://id.example/oauth/token",
                                               text: oauthText(\.tokenURL))
                        SiteConfigurationField(caption: "CLIENT ID",
                                               placeholder: "client id",
                                               text: oauthText(\.clientID))
                        SiteConfigurationField(caption: "SCOPE",
                                               placeholder: "openid",
                                               text: oauthText(\.scope))
                        if oauthGrant.wrappedValue.usesBrowser {
                            SiteConfigurationField(caption: "CALLBACK URL",
                                                   placeholder: "http://localhost:8234/callback",
                                                   text: oauthText(\.callbackURL))
                                .transition(.fadeIn)
                        }
                    }
                    .transition(.fadeIn)
                }
            }
            .smoothlyResizes(when: [oauthEnabled.wrappedValue, oauthGrant.wrappedValue.usesBrowser])
        }
    }

    private func editorCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) { content() }
            .padding(Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(Typography.label)
                .foregroundStyle(Theme.deletion)
                .frame(width: ControlHeight.lg, height: ControlHeight.lg)
                .surface(Theme.deletion.opacity(0.07), cornerRadius: Radius.control,
                         border: Theme.deletion.opacity(0.2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift(amount: Motion.smallLift)
        .padding(.top, Space.xl)
    }

    private var oauthEnabled: Binding<Bool> {
        Binding(get: { draft.dispatch?.oauth != nil }, set: { enabled in
            var dispatch = draft.dispatch ?? SiteDefaults.DispatchConfig()
            dispatch.oauth = enabled ? (dispatch.oauth ?? SiteDefaults.DispatchConfig.OAuth(
                grant: .authorizationCodePKCE,
                callbackURL: "http://localhost:8234/callback")) : nil
            draft.dispatch = dispatch
        })
    }

    private var oauthGrant: Binding<GrantType> {
        Binding(get: { draft.dispatch?.oauth?.grant ?? .authorizationCodePKCE }, set: { grant in
            var dispatch = draft.dispatch ?? SiteDefaults.DispatchConfig()
            var oauth = dispatch.oauth ?? SiteDefaults.DispatchConfig.OAuth()
            oauth.grant = grant
            dispatch.oauth = oauth
            draft.dispatch = dispatch
        })
    }

    private func oauthText(_ keyPath: WritableKeyPath<SiteDefaults.DispatchConfig.OAuth, String?>)
        -> Binding<String> {
        Binding(get: { draft.dispatch?.oauth?[keyPath: keyPath] ?? "" }, set: { value in
            var dispatch = draft.dispatch ?? SiteDefaults.DispatchConfig()
            var oauth = dispatch.oauth ?? SiteDefaults.DispatchConfig.OAuth()
            oauth[keyPath: keyPath] = value
            dispatch.oauth = oauth
            draft.dispatch = dispatch
        })
    }

    private func optional(_ value: Binding<String?>) -> Binding<String> {
        Binding(get: { value.wrappedValue ?? "" }, set: { value.wrappedValue = $0 })
    }

    private func optionalBool(_ value: Binding<Bool?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue ?? false }, set: { value.wrappedValue = $0 })
    }

    private func save() {
        do {
            let cleaned = try SiteConfigurationForm.cleaned(draft, aspect: .editor(section))
            let defaults = try SiteConfigurationImporter.install(cleaned)
            draft = defaults
            saved = defaults
            failure = nil
            onSave(defaults)
        } catch {
            failure = error.localizedDescription
        }
    }
}

private struct SiteConfigurationField: View {
    let caption: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionLabel(caption, style: .field)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(Typography.data)
                .padding(.horizontal, Space.lg)
                .frame(height: ControlHeight.lg)
                .fieldSurface(cornerRadius: Radius.card)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
