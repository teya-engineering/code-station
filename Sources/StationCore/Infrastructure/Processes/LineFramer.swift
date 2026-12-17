import Foundation

// Cuts a stream of bytes into lines. Reads off a pipe do not line up with lines, so the
// tail of a read is held back until the rest of its line arrives.
//
// It works on bytes rather than on decoded text: a read can end in the middle of a
// multi-byte character, which would decode as garbage.
package struct LineFramer {

    package init() {
    }
    private var buffer = Data()
    // Where the first line not yet handed out begins.
    private var head = 0
    // How much of that line has been searched for its end. A long line arrives over many
    // reads, and searching it from its start each time would cost more with every read.
    private var searched = 0

    package mutating func append(_ data: Data) { buffer.append(data) }

    // The next whole line, without its new line. Nil when the rest is still arriving.
    package mutating func next() -> Data? {
        guard let end = buffer[(head + searched)...].firstIndex(of: 0x0A) else {
            searched = buffer.count - head
            // Lines already handed out are dropped in one go, here, rather than one
            // shuffle of the buffer for each line.
            if head > 0 {
                buffer.removeSubrange(..<head)
                head = 0
            }
            return nil
        }
        let line = buffer.subdata(in: head..<end)
        head = end + 1
        searched = 0
        return line
    }

    // Whatever is left when the stream closes: the last line may have no new line.
    package mutating func rest() -> Data {
        let rest = buffer.subdata(in: head..<buffer.count)
        buffer = Data()
        head = 0
        searched = 0
        return rest
    }
}
