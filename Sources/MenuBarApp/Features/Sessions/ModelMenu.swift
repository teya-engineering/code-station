import Foundation
import StationCore

// What the menu behind a session's model pill shows. It is worked out from the session's
// settings alone, so the rows and the sentences can be checked without a window.
struct ModelMenu {
    var agent: AgentKind
    var options: [ModelChoice.Option]
    var model: String?
    // A session with no turns has no cached context for another model to miss.
    var hasTurns = false

    static let cacheWarning = "A different model may not reuse the cached context."

    func menu(pickModel: @escaping (String?) -> Void = { _ in }) -> TileMenu {
        TileMenu(icon: "cpu", title: "Model", role: "does the work",
                 hint: "The model that runs every turn of this session.",
                 rows: rows(pick: pickModel),
                 summary: TileMenu.Line([.plain("From your next prompt, "), .strong(modelWords),
                                         .plain(" does the work.")]))
    }

    private var modelWords: String {
        guard let model else { return "\(agent.title)'s default model" }
        return options.first { $0.id == model }?.title ?? ModelChoice.shortName(of: model)
    }

    private func rows(pick: @escaping (String?) -> Void) -> [TileMenu.Row] {
        var options = options
        // A model set by its full id has no row of its own, so it gets one while picked.
        if let model, !options.contains(where: { $0.id == model }) {
            options.append(ModelChoice.Option(id: model, title: ModelChoice.shortName(of: model),
                                              detail: "A model named by its full id.",
                                              caption: "Named by its full id"))
        }
        return options.map { option in
            let checked = option.id == model
            let warning = hasTurns && !checked ? " \(Self.cacheWarning)" : ""
            return TileMenu.Row(id: option.id ?? "default", icon: ModelChoice.symbol(of: option.id),
                                label: option.title, caption: option.caption ?? option.detail,
                                checked: checked,
                                hint: TileMenu.Line(option.detail + warning)) { pick(option.id) }
        }
    }
}
