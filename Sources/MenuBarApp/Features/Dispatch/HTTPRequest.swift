import Foundation
import SwiftUI
import StationCore

extension HTTPMethod {
    // Reading down a list of requests, the method is what you scan for, so each one is
    // tinted: green for the safe read, warmer colours the more the call changes.
    var tint: Color {
        switch self {
        case .get, .head: Theme.addition
        case .post, .put: Theme.secret
        case .patch: Color(red: 0.35, green: 0.40, blue: 0.51)
        case .delete: Theme.deletion
        }
    }
}

struct RequestFolder: Identifiable, Codable, Equatable {
    static let defaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let `default` = RequestFolder(id: defaultID, name: "Default")

    var id = UUID()
    var name: String

    var isDefault: Bool { id == Self.defaultID }

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

// Folders and requests are saved together so moving a request only changes one local
// collection. The custom decoder accepts a missing folders key for early collection
// files that only introduced the enclosing object.
struct SavedRequestCollection: Codable, Equatable {
    var folders: [RequestFolder]
    var requests: [SavedRequest]
    // A starter request is marked when first offered, even if an identical request was
    // already saved. Deleting it later is then a lasting choice rather than a reason for
    // the site file to put it back on every launch.
    var importedSiteRequestIDs: [UUID]
    // The folders the user has opened. A folder starts closed, so one that is missing
    // here stays closed the next time the tool opens.
    var expandedFolderIDs: [UUID]
    var workbench: DispatchWorkbenchState

    init(folders: [RequestFolder] = [],
         requests: [SavedRequest] = [],
         importedSiteRequestIDs: [UUID] = [],
         expandedFolderIDs: [UUID] = [],
         workbench: DispatchWorkbenchState = .init()) {
        self.folders = folders
        self.requests = requests
        self.importedSiteRequestIDs = importedSiteRequestIDs
        self.expandedFolderIDs = expandedFolderIDs
        self.workbench = workbench
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        folders = try container.decodeIfPresent([RequestFolder].self, forKey: .folders) ?? []
        requests = try container.decodeIfPresent([SavedRequest].self, forKey: .requests) ?? []
        importedSiteRequestIDs = try container.decodeIfPresent(
            [UUID].self, forKey: .importedSiteRequestIDs) ?? []
        expandedFolderIDs = try container.decodeIfPresent([UUID].self,
                                                          forKey: .expandedFolderIDs) ?? []
        workbench = try container.decodeIfPresent(DispatchWorkbenchState.self, forKey: .workbench) ?? .init()
    }
}

// One run of a request. The failure case still carries the elapsed time, since a call
// that hangs until it times out is itself the useful part of the answer.
struct HTTPResult: Equatable {
    var status: Int
    var headers: [HeaderField]
    var body: String
    var duration: TimeInterval
    var byteCount: Int
    var failure: String?
    var isTruncated = false

    // What a send that was called off is stored as, so it can be told from one the
    // network failed.
    static let cancelled = "Cancelled."

    var wasCancelled: Bool { failure == Self.cancelled }

    var statusText: String {
        guard failure == nil else { return "Failed" }
        return "\(status) \(status == 200 ? "OK" : HTTPURLResponse.localizedString(forStatusCode: status).capitalized)"
    }

    var tint: Color {
        if failure != nil { return Theme.deletion }
        switch status {
        case 200..<300: return Theme.addition
        case 300..<400: return Theme.secret
        default: return Theme.deletion
        }
    }
}

