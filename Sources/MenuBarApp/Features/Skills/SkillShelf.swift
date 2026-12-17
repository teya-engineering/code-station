import Foundation
import StationCore

// Kiro and OpenCode have no command that installs marketplace packages, but each loads
// every `skills/<name>/SKILL.md` in its own folder. So a marketplace package reaches them
// by copying the package's skills there. Each copy carries a marker naming the package it
// came from, which is how the installed list is read back and how an update or removal
// finds the copies, never touching a skill the person put there themselves. Only skills
// are copied: a package's agents, commands, hooks and MCP servers have no place there.
struct SkillShelf: Sendable {
    static let markerName = ".code-station-package.json"

    struct Marker: Codable, Equatable, Sendable {
        let package: String
        let marketplace: String
        let version: String
    }

    struct Failure: Error, LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    let directory: URL
    // The agent the skills are for, as messages name it.
    var agent = "Kiro"

    // The shelf for every host that takes copies rather than its own plugin command.
    static var standard: [SkillHost: SkillShelf] {
        [.kiro: SkillShelf(directory: AgentKind.kiro.configDirectory()
            .appendingPathComponent("skills", isDirectory: true)),
         .opencode: SkillShelf(directory: AgentKind.opencode.configDirectory()
            .appendingPathComponent("skills", isDirectory: true), agent: "OpenCode")]
    }

    // Installed packages, keyed `package@marketplace`, for the marketplaces asked about.
    func installations(marketplaces: Set<String>) -> [String: SkillInstallation] {
        var result: [String: SkillInstallation] = [:]
        for (_, marker) in markers() where marketplaces.contains(marker.marketplace) {
            result["\(marker.package)@\(marker.marketplace)"] = SkillInstallation(
                version: marker.version, enabled: true)
        }
        return result
    }

    // Copies the package's skills in. A reinstall or update replaces the package's own
    // copies; a skill of the same name from anywhere else stops the install untouched.
    func install(package: String, marketplace: String, version: String?, from packageFolder: URL) throws {
        let files = FileManager.default
        let skillsFolder = packageFolder.appendingPathComponent("skills", isDirectory: true)
        let skills = ((try? files.contentsOfDirectory(at: skillsFolder, includingPropertiesForKeys: nil)) ?? [])
            .filter { files.fileExists(atPath: $0.appendingPathComponent("SKILL.md").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !skills.isEmpty else {
            throw Failure(message: "This package has no skills \(agent) can use.")
        }
        let owned = Set(markers().filter { $0.1.package == package && $0.1.marketplace == marketplace }
            .map(\.0.lastPathComponent))
        for skill in skills where !owned.contains(skill.lastPathComponent)
            && files.fileExists(atPath: directory.appendingPathComponent(skill.lastPathComponent).path) {
            throw Failure(message: "\(agent) already has a skill named \(skill.lastPathComponent) from somewhere else.")
        }

        let marker = Marker(package: package, marketplace: marketplace,
                            version: version ?? Self.manifestVersion(in: packageFolder) ?? "unknown")
        let markerData = try JSONEncoder().encode(marker)
        // Staged beside the shelf, so each skill lands with one move and the agent never reads
        // a half-copied one.
        let staging = directory.appendingPathComponent(".code-station-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        for skill in skills {
            let copy = staging.appendingPathComponent(skill.lastPathComponent, isDirectory: true)
            try files.copyItem(at: skill, to: copy)
            try markerData.write(to: copy.appendingPathComponent(Self.markerName))
        }
        // The old copies are set aside rather than deleted, so a move that fails can put
        // the package back the way it was.
        let previous = staging.appendingPathComponent(".previous", isDirectory: true)
        try files.createDirectory(at: previous, withIntermediateDirectories: true)
        var setAside: [URL] = []
        var placed: [URL] = []
        do {
            for (folder, marker) in markers() where marker.package == package && marker.marketplace == marketplace {
                try files.moveItem(at: folder, to: previous.appendingPathComponent(folder.lastPathComponent))
                setAside.append(folder)
            }
            for skill in skills {
                let target = directory.appendingPathComponent(skill.lastPathComponent)
                try files.moveItem(at: staging.appendingPathComponent(skill.lastPathComponent), to: target)
                placed.append(target)
            }
        } catch {
            for target in placed { try? files.removeItem(at: target) }
            for folder in setAside {
                try? files.moveItem(at: previous.appendingPathComponent(folder.lastPathComponent), to: folder)
            }
            throw error
        }
    }

    func remove(package: String, marketplace: String) throws {
        for (folder, marker) in markers() where marker.package == package && marker.marketplace == marketplace {
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func markers() -> [(URL, Marker)] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(Self.markerName)),
                  let marker = try? JSONDecoder().decode(Marker.self, from: data) else { return nil }
            return (folder, marker)
        }
    }

    private static func manifestVersion(in packageFolder: URL) -> String? {
        for path in [".claude-plugin/plugin.json", "plugin.json"] {
            guard let data = try? Data(contentsOf: packageFolder.appendingPathComponent(path)),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let version = object["version"] as? String, !version.isBlank else { continue }
            return version
        }
        return nil
    }

    // Where a package's files sit inside the marketplace's own copy. Only a package kept
    // in the marketplace's repository can be copied; one fetched from elsewhere cannot.
    static func packageFolder(source: String?, marketplaceRoot: URL) throws -> URL {
        guard let source, !source.isBlank, !source.contains("://"), !source.hasPrefix("/") else {
            throw Failure(message: "Only packages kept in the marketplace's own repository can be copied.")
        }
        let folder = marketplaceRoot.appendingPathComponent(source, isDirectory: true).standardizedFileURL
        let root = marketplaceRoot.standardizedFileURL.path
        // A marketplace of one package often keeps it at its own root, as "./".
        guard folder.path == root || folder.path.hasPrefix(root + "/") else {
            throw Failure(message: "Only packages kept in the marketplace's own repository can be copied.")
        }
        return folder
    }
}
