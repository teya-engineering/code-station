import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// Reads off a pipe end wherever they like, so the framer has to give the same lines
// however the bytes are cut up.
struct LineFramerTests {
    private func lines(_ framer: inout LineFramer) -> [String] {
        var lines: [String] = []
        while let line = framer.next() { lines.append(String(decoding: line, as: UTF8.self)) }
        return lines
    }

    @Test func givesTheSameLinesHoweverTheBytesAreCut() {
        let text = "first\n\nsecond line\nthird é\nlast without an end"
        let bytes = Data(text.utf8)
        for size in [1, 2, 3, 7, bytes.count] {
            var framer = LineFramer()
            var found: [String] = []
            var start = 0
            while start < bytes.count {
                let end = min(start + size, bytes.count)
                framer.append(bytes.subdata(in: start..<end))
                found += lines(&framer)
                start = end
            }
            #expect(found == ["first", "", "second line", "third é"])
            #expect(String(decoding: framer.rest(), as: UTF8.self) == "last without an end")
            #expect(framer.rest().isEmpty)
        }
    }

    @Test func aLineLeftUnreadIsStillThereAfterMoreArrives() {
        var framer = LineFramer()
        framer.append(Data("one\ntwo\nthr".utf8))
        #expect(framer.next() == Data("one".utf8))
        framer.append(Data("ee\n".utf8))
        #expect(lines(&framer) == ["two", "three"])
        #expect(framer.rest().isEmpty)
    }

    // The search carries on from where it stopped, so the work grows with the size of
    // the line and not with the number of reads it came in.
    @Test func aLongLineInManyReadsIsQuick() {
        var framer = LineFramer()
        let piece = Data(repeating: UInt8(ascii: "a"), count: 4096)
        let started = Date()
        for _ in 0..<4096 {
            framer.append(piece)
            #expect(framer.next() == nil)
        }
        framer.append(Data([0x0A]))
        #expect(framer.next()?.count == 4096 * 4096)
        #expect(Date().timeIntervalSince(started) < 5)
    }
}
