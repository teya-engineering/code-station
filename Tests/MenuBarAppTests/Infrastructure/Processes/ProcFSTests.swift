import Foundation
import Testing
@testable import StationCore

struct ProcFSTests {
    @Test func readsTheParentGroupAndStartFromAStatLine() throws {
        let line = "4242 (node) S 4200 4242 4242 0 -1 4194560 1210 0 0 0 12 3 0 0 20 0 11 0 "
            + "987654 1234567 890 18446744073709551615 1 1 0 0 0 0 0 4096 0 0 0 0 17 3 0 0 0 0 0\n"
        let stat = try #require(ProcFS.parseStat(line))
        #expect(stat == ProcFS.Stat(pid: 4242, parent: 4200, group: 4242, startTicks: 987654))
    }

    // A program may name itself anything, brackets and spaces included.
    @Test func countsFieldsFromTheLastClosingBracket() throws {
        let line = "77 (a (b) c) R 1 77 77 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 555 0 0\n"
        let stat = try #require(ProcFS.parseStat(line))
        #expect(stat.parent == 1)
        #expect(stat.group == 77)
        #expect(stat.startTicks == 555)
    }

    @Test func aShortOrBrokenStatLineReadsAsNothing() {
        #expect(ProcFS.parseStat("") == nil)
        #expect(ProcFS.parseStat("12 (sh) S 1 12") == nil)
        #expect(ProcFS.parseStat("twelve (sh) S 1 12 12 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 5") == nil)
    }

    @Test func readsMemoryLinesInBytes() {
        let status = """
            Name:\tnode
            VmPeak:\t  900000 kB
            VmHWM:\t   51200 kB
            VmRSS:\t   40960 kB
            VmSwap:\t    1024 kB
            Threads:\t11
            """
        let fields = ProcFS.statusFields(status)
        #expect(fields["VmRSS"] == 40960 * 1024)
        #expect(fields["VmSwap"] == 1024 * 1024)
        #expect(fields["VmHWM"] == 51200 * 1024)
        #expect(fields["Threads"] == nil)
    }
}
