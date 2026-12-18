import Foundation
import Testing
@testable import StationCore
@testable import StationEngine

struct ConnectionFileTests {
    @Test func goesInTheRuntimeFolderWhenThereIsOne() {
        let url = ConnectionFile.location(environment: ["XDG_RUNTIME_DIR": "/run/user/1000"])
        #expect(url.path == "/run/user/1000/code-station/engine.json")
    }

    @Test func fallsBackToTheDataFolder() {
        #expect(ConnectionFile.location(environment: [:]) == AppPaths.support.appendingPathComponent("engine.json"))
        #expect(ConnectionFile.location(environment: ["XDG_RUNTIME_DIR": ""])
                == AppPaths.support.appendingPathComponent("engine.json"))
    }

    // The token is as good as a login, so nobody else on the machine may read it, even
    // when an older file with looser permissions was there first.
    @Test func onlyTheAccountCanReadIt() throws {
        let scratch = ScratchDirectory()
        let file = ConnectionFile(url: scratch.path("run/code-station/engine.json"))
        try FileManager.default.createDirectory(at: file.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.url.path, contents: Data("old".utf8),
                                       attributes: [.posixPermissions: 0o644])

        try file.write(.init(address: "ws://127.0.0.1:4100/socket/A", token: "secret"))

        let attributes = try FileManager.default.attributesOfItem(atPath: file.url.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let written = try JSONDecoder().decode(ConnectionFile.Contents.self, from: Data(contentsOf: file.url))
        #expect(written == .init(address: "ws://127.0.0.1:4100/socket/A", token: "secret"))

        file.remove()
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }
}
