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
