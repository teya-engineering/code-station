import Foundation

extension Sequence {
    // Each element once, in the order given. Two elements with the same key are the same
    // one, and the first of them is kept.
    package func uniqued<Key: Hashable>(on key: (Element) -> Key) -> [Element] {
        var seen = Set<Key>()
        return filter { seen.insert(key($0)).inserted }
    }
}

extension Sequence where Element: Hashable {
    // Each element once, in the order given.
    package func uniqued() -> [Element] { uniqued { $0 } }
}

extension Array where Element: Identifiable {
    // Where the element with this id sits. A plain search copies every element it passes,
    // and a large struct looked up by each row of the sidebar on every render made
    // changing the selection slow. Reading through the buffer compares the ids in place.
    package func position(of id: Element.ID) -> Int? {
        withUnsafeBufferPointer { buffer in
            buffer.indices.first { buffer[$0].id == id }
        }
    }

    package func element(withID id: Element.ID) -> Element? {
        position(of: id).map { self[$0] }
    }
}
