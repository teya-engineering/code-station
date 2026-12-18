import Foundation
import Observation
import StationCore

// The saved requests, kept as one JSON file next to the projects store.
@MainActor
@Observable
final class DispatchStore {
    static let minimumResponseHeight: CGFloat = 120

    private(set) var requests: [SavedRequest] = []
    private(set) var folders: [RequestFolder] = []
    var workbench = DispatchWorkbenchState() {
        didSet { if workbench != oldValue { scheduleSave() } }
    }
    var selectedID: UUID? {
        get { workbench.selectedID }
        set { workbench.selectedID = newValue }
    }
    private var expandedFolderIDs: Set<UUID> = []
    private var importedSiteRequestIDs: Set<UUID> = []

    // One height for the whole tool, so the pane keeps its size across requests.
    // It lives here rather than in the view, which is remade on every selection.
    var responseHeight: CGFloat {
        get { workbench.responseHeight }
        set { workbench.responseHeight = newValue }
    }

    let storeURL: URL
    private(set) var loadError: String?
    private(set) var saveError: String?
    private(set) var hasPendingChanges = false

    // Editing a URL is one write per keystroke, so those are coalesced into one file
    // write the way the project store does it.
    @ObservationIgnored private lazy var saver = DebouncedSaver { [weak self] in self?.save() }

    var selected: SavedRequest? { requests.first { $0.id == selectedID } }

    var siteConfigurationRequests: [SiteDefaults.DispatchConfig.Request] {
        requests.compactMap { request in
            guard importedSiteRequestIDs.contains(request.id) else { return nil }
            return SiteDefaults.DispatchConfig.Request(name: request.name,
                                                       method: request.method,
                                                       url: request.url)
        }
    }

    init(storeURL: URL? = nil, siteDefaults: SiteDefaults = .current) {
        self.storeURL = storeURL ?? Self.defaultStoreURL()
        load(siteDefaults)
    }

    func applySiteDefaults(_ defaults: SiteDefaults) {
        // Without a saved collection, the requests in memory came from the previously
        // loaded site file and can be replaced. A saved collection belongs to the user,
        // so an explicit import adds only starter requests it does not already contain.
        guard FileManager.default.fileExists(atPath: storeURL.path) else {
            folders = [.default]
            requests = []
            seed(from: defaults)
            save()
            return
        }

        var changed = false
        for var request in defaults.dispatchRequests {
            guard importedSiteRequestIDs.insert(request.id).inserted else { continue }
            let alreadySaved = requests.contains {
                $0.name == request.name && $0.method == request.method && $0.url == request.url
            }
            if !alreadySaved {
                request.folderID = RequestFolder.defaultID
                requests.append(request)
            }
            changed = true
        }
        guard changed else { return }
        expandedFolderIDs.insert(RequestFolder.defaultID)
        save()
    }

    // A reset replaces the requests owned by site configuration and leaves requests the
    // user created in Dispatch alone. The tracked IDs also include site requests the user
    // deleted, so a reset can restore them without mistaking personal requests for defaults.
    func resetSiteRequests(to defaults: SiteDefaults) {
        if let selectedID, importedSiteRequestIDs.contains(selectedID) {
            self.selectedID = nil
        }
        requests.removeAll { importedSiteRequestIDs.contains($0.id) }
        seed(from: defaults)
        save()
    }

    // The site file's starter requests go into Default and are remembered as imported,
    // so a reset can tell them from the user's own. Default opens when there is
    // something in it to see.
    private func seed(from defaults: SiteDefaults) {
        let siteRequests = defaults.dispatchRequests
        importedSiteRequestIDs = Set(siteRequests.map(\.id))
        for var request in siteRequests {
            request.folderID = RequestFolder.defaultID
            requests.append(request)
        }
        if !siteRequests.isEmpty { expandedFolderIDs.insert(RequestFolder.defaultID) }
    }

    private static func defaultStoreURL() -> URL {
        let environment = ProcessInfo.processInfo.environment
        if let path = environment["CODE_STATION_DISPATCH_STORE"]
            ?? environment["CONDUCTOR_DISPATCH_STORE"]
            ?? environment["CONDUCTOR_POSTMAN_STORE"] {
            return URL(fileURLWithPath: path)
        }
        return AppPaths.supportFile("dispatch.json", moving: [
            AppPaths.support.appendingPathComponent("postman.json"),
            AppPaths.legacy("dispatch.json"),
            AppPaths.legacy("postman.json")
        ])
    }

    // MARK: - Editing

    @discardableResult
    func add(_ request: SavedRequest = SavedRequest(name: "New request"),
             to folderID: UUID? = nil) -> SavedRequest {
        var request = request
        let folderID = validFolderID(folderID)
        request.folderID = folderID
        requests.append(request)
        selectedID = request.id
        expandedFolderIDs.insert(folderID)
        save()
        return request
    }

    func update(_ request: SavedRequest) {
        guard let i = requests.firstIndex(where: { $0.id == request.id }) else { return }
        guard requests[i] != request else { return }
        requests[i] = request
        scheduleSave()
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmed
        guard !name.isEmpty,
              let index = requests.firstIndex(where: { $0.id == id }),
              requests[index].name != name else { return }
        requests[index].name = name
        save()
    }

    func remove(_ id: UUID) {
        requests.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
        save()
    }

    // Answers with the copy's id, since a request's password is not kept here and the
    // caller has to carry it over itself.
    @discardableResult
    func duplicate(_ id: UUID) -> UUID? {
        guard let source = requests.first(where: { $0.id == id }) else { return nil }
        var copy = source
        copy.id = UUID()
        copy.name = source.name + " copy"
        // Row ids have to be fresh too, or edits to the copy would land on both rows.
        let fresh = { (rows: [HeaderField]) in
            rows.map { HeaderField(key: $0.key, value: $0.value, enabled: $0.enabled) }
        }
        copy.headers = fresh(source.headers)
        copy.queryParams = fresh(source.queryParams)
        copy.pathParams = fresh(source.pathParams)
        requests.append(copy)
        selectedID = copy.id
        save()
        return copy.id
    }

    @discardableResult
    func addFolder(named name: String = "New folder") -> RequestFolder {
        let folder = RequestFolder(name: name)
        folders.append(folder)
        expandedFolderIDs.insert(folder.id)
        save()
        return folder
    }

    func renameFolder(_ id: UUID, to name: String) {
        let name = name.trimmed
        guard id != RequestFolder.defaultID,
              !name.isEmpty,
              let index = folders.firstIndex(where: { $0.id == id }) else { return }
        guard folders[index].name != name else { return }
        folders[index].name = name
        scheduleSave()
    }

    func removeFolder(_ id: UUID) {
        guard id != RequestFolder.defaultID,
              folders.contains(where: { $0.id == id }) else { return }
        let hadRequests = requests.contains { $0.folderID == id }
        folders.removeAll { $0.id == id }
        requests = requests.map { request in
            guard request.folderID == id else { return request }
            var request = request
            request.folderID = RequestFolder.defaultID
            return request
        }
        // The rescued requests land in Default, so open it rather than let them look lost.
        if hadRequests {
            expandedFolderIDs.insert(RequestFolder.defaultID)
        }
        expandedFolderIDs.remove(id)
        save()
    }

    // A folder shows its requests in list order, so one moved into it goes to the end
    // of the list and shows up last.
    func move(_ requestID: UUID, to folderID: UUID?) {
        guard let index = requests.firstIndex(where: { $0.id == requestID }) else { return }
        let folderID = validFolderID(folderID)
        guard requests[index].folderID != folderID else { return }
        var request = requests.remove(at: index)
        request.folderID = folderID
        requests.append(request)
        expandedFolderIDs.insert(folderID)
        save()
    }

    // Puts a request right before or after another one, taking that one's folder.
    func move(_ requestID: UUID, beside targetID: UUID, after: Bool) {
        guard requestID != targetID,
              requests.contains(where: { $0.id == targetID }),
              let index = requests.firstIndex(where: { $0.id == requestID }) else { return }
        let original = requests
        var request = requests.remove(at: index)
        let targetIndex = requests.firstIndex { $0.id == targetID }!
        request.folderID = requests[targetIndex].folderID
        requests.insert(request, at: after ? targetIndex + 1 : targetIndex)
        guard requests != original else { return }
        save()
    }

    func requests(in folderID: UUID?) -> [SavedRequest] {
        requests.filter { $0.folderID == folderID }
    }

    func visibleRequests(in folderID: UUID, matching query: String) -> [SavedRequest] {
        let matches = requests(in: folderID).filter { request in
            let query = query.trimmed
            return query.isEmpty || "\(request.name) \(request.method.rawValue) \(request.url)"
                .localizedStandardContains(query)
        }
        return matches.filter(\.isPinned) + matches.filter { !$0.isPinned }
    }

    func togglePin(_ id: UUID) {
        guard let index = requests.firstIndex(where: { $0.id == id }) else { return }
        requests[index].isPinned.toggle()
        save()
    }

    func requestCount(in folderID: UUID) -> Int {
        requests(in: folderID).count
    }

    func isExpanded(_ folderID: UUID) -> Bool {
        expandedFolderIDs.contains(folderID)
    }

    func toggleFolder(_ folderID: UUID) {
        guard folders.contains(where: { $0.id == folderID }) else { return }
        if expandedFolderIDs.contains(folderID) {
            expandedFolderIDs.remove(folderID)
        } else {
            expandedFolderIDs.insert(folderID)
        }
        scheduleSave()
    }

    // MARK: - Persistence

    private func scheduleSave() {
        hasPendingChanges = true
        saver.schedule()
    }

    @discardableResult
    func save() -> Bool {
        saver.cancel()
        guard loadError == nil else {
            saveError = "Changes were not saved because the existing request file could not be loaded."
            return false
        }
        do {
            // Written in folder order rather than set order, so a save that changes
            // nothing writes the same bytes every time.
            let openFolderIDs = folders.map(\.id).filter(expandedFolderIDs.contains)
            let importedIDs = importedSiteRequestIDs.sorted {
                $0.uuidString < $1.uuidString
            }
            try PersistentFile.saveJSON(SavedRequestCollection(folders: folders,
                                                               requests: requests,
                                                               importedSiteRequestIDs: importedIDs,
                                                               expandedFolderIDs: openFolderIDs,
                                                               workbench: workbench),
                                        to: storeURL)
            saveError = nil
            hasPendingChanges = false
            return true
        } catch {
            saveError = PersistentFile.saveMessage(for: storeURL, error: error)
            return false
        }
    }

    private func load(_ defaults: SiteDefaults) {
        let data: Data?
        do {
            data = try PersistentFile.readIfPresent(storeURL)
        } catch {
            loadError = PersistentFile.loadMessage(for: storeURL, error: error)
            folders = [.default]
            requests = []
            return
        }

        guard let data else {
            loadError = nil
            folders = [.default]
            seed(from: defaults)
            return
        }

        let decoder = PersistentFile.makeDecoder()
        var openFolderIDs: [UUID] = []
        if let saved = try? decoder.decode(SavedRequestCollection.self, from: data) {
            folders = saved.folders
            requests = saved.requests
            importedSiteRequestIDs = Set(saved.importedSiteRequestIDs)
            openFolderIDs = saved.expandedFolderIDs
            workbench = saved.workbench
        } else if let saved = try? decoder.decode([SavedRequest].self, from: data) {
            // A file from before folders existed is a bare list of requests.
            folders = []
            requests = saved
            importedSiteRequestIDs = []
        } else {
            loadError = "The request file at \(storeURL.path) could not be parsed. Fix or remove it before saving changes."
            folders = [.default]
            requests = []
            return
        }
        loadError = nil
        if !requests.contains(where: { $0.id == selectedID }) { selectedID = nil }

        if !folders.contains(where: \.isDefault) {
            folders.insert(.default, at: 0)
        }
        let folderIDs = Set(folders.map(\.id))
        requests = requests.map { request in
            guard let folderID = request.folderID, folderIDs.contains(folderID) else {
                var request = request
                request.folderID = RequestFolder.defaultID
                return request
            }
            return request
        }
        // Folders open closed. Only the ones the user left open come back open, and a
        // folder that has since been deleted is dropped.
        expandedFolderIDs = Set(openFolderIDs).intersection(folderIDs)
        applySiteDefaults(defaults)
    }

    private func validFolderID(_ folderID: UUID?) -> UUID {
        guard let folderID, folders.contains(where: { $0.id == folderID }) else {
            return RequestFolder.defaultID
        }
        return folderID
    }
}
