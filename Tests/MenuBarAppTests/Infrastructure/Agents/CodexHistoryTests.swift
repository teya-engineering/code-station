import Foundation
import Testing
@testable import StationCore

struct CodexHistoryTests {
    private let folder = ScratchDirectory(prefix: "codex-history")
    private var log: URL { folder.path("requests.log") }
    private var codex: URL { folder.path("codex") }

    // A fake `codex app-server`. Live threads come in two pages, archived ones in one, and
    // `onList` can replace the answer to every list. JSONSerialization writes "/" as "\/",
    // so methods are matched by the part after the slash.
    private func fakeCodex(onList: String? = nil) throws {
        let list = onList ?? """
                    case "$line" in
                        *'"archived":true'*) printf '{"id":%s,"result":{"data":[{"id":"archived-1"}],"nextCursor":null}}\\n' "$id" ;;
                        *'"cursor":"page-2"'*) printf '{"id":%s,"result":{"data":[{"id":"live-3"}],"nextCursor":null}}\\n' "$id" ;;
                        *) printf '{"id":%s,"result":{"data":[{"id":"live-1"},{"id":"live-2"}],"nextCursor":"page-2"}}\\n' "$id" ;;
                    esac
        """
        try FixtureCLI.write("""
        while IFS= read -r line; do
            printf '%s\\n' "$line" >> "$folder/requests.log"
            id=$(printf '%s' "$line" | sed -n 's/.*"id":\\([0-9][0-9]*\\).*/\\1/p')
            case "$line" in
                *'"initialize"'*) printf '{"id":%s,"result":{}}\\n' "$id" ;;
                *'list"'*)
        \(list)
                    ;;
                *'"live-2"'*) printf '{"id":%s,"error":{"code":-32600,"message":"busy"}}\\n' "$id" ;;
                *'delete"'*) printf '{"id":%s,"result":{}}\\n' "$id" ;;
            esac
        done
        """, to: codex)
    }

    private func deletedIDs() throws -> [String] {
        try String(contentsOf: log, encoding: .utf8)
            .split(separator: "\n")
            .filter { $0.contains("delete\"") }
            .compactMap { $0.firstMatch(of: /"threadId":"([^"]+)"/).map { String($0.1) } }
    }

    @Test func deletesEveryThreadFiledUnderTheFolderLiveAndArchived() async throws {
        try fakeCodex()

        let deleted = await CodexHistory.remove(folder: "/worktrees/api-1f2e", executable: codex.path)

        #expect(try deletedIDs() == ["archived-1", "live-1", "live-2", "live-3"])
        // The thread Codex refused is not counted.
        #expect(deleted == 3)
        let requests = try String(contentsOf: log, encoding: .utf8)
        #expect(requests.contains(#""cwd":["\/worktrees\/api-1f2e"]"#))
    }

    @Test func deletesNothingWhenTheListFails() async throws {
        try fakeCodex(onList: """
                    printf '{"id":%s,"error":{"code":-32603,"message":"no store"}}\\n' "$id"
        """)

        let deleted = await CodexHistory.remove(folder: "/worktrees/api-1f2e", executable: codex.path)

        #expect(deleted == 0)
        #expect(try deletedIDs().isEmpty)
    }

    @Test func doesNothingWithoutCodex() async {
        #expect(await CodexHistory.remove(folder: "/worktrees/api-1f2e", executable: nil) == 0)
    }
}
