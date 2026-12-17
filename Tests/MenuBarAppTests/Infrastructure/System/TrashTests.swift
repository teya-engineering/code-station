import Foundation
import Testing
@testable import StationCore

struct TrashTests {
    @Test func movesTheItemAndNotesWhereItCameFrom() throws {
        let scratch = ScratchDirectory()
        let file = scratch.path("notes with space.txt")
        try Data("hello".utf8).write(to: file)
        let dataHome = scratch.path("share")
        let now = try #require(ISO8601DateFormatter().date(from: "2026-03-04T05:06:07Z"))

        try Trash.moveToFreedesktopTrash(file, dataHome: dataHome, now: now)

        #expect(!FileManager.default.fileExists(atPath: file.path))
        let trashed = dataHome.appendingPathComponent("Trash/files/notes with space.txt")
        #expect(try String(contentsOf: trashed, encoding: .utf8) == "hello")
        let note = try String(
            contentsOf: dataHome.appendingPathComponent("Trash/info/notes with space.txt.trashinfo"),
            encoding: .utf8)
        #expect(note.hasPrefix("[Trash Info]\nPath=/"))
        #expect(note.contains("notes%20with%20space.txt\n"))
        #expect(note.contains("DeletionDate=2026-03-04T"))
    }

    @Test func aSecondItemOfTheSameNameIsKeptBesideTheFirst() throws {
        let scratch = ScratchDirectory()
        let dataHome = scratch.path("share")
        for folder in ["one", "two"] {
            let directory = scratch.path(folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("a.txt")
            try Data(folder.utf8).write(to: file)
            try Trash.moveToFreedesktopTrash(file, dataHome: dataHome)
        }
        let files = dataHome.appendingPathComponent("Trash/files")
        #expect(try String(contentsOf: files.appendingPathComponent("a.txt"), encoding: .utf8) == "one")
        #expect(try String(contentsOf: files.appendingPathComponent("a.txt 2"), encoding: .utf8) == "two")
        #expect(FileManager.default.fileExists(
            atPath: dataHome.appendingPathComponent("Trash/info/a.txt 2.trashinfo").path))
    }
}
