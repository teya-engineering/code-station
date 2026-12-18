import Foundation

package struct DiffComparisonRow: Identifiable {
    package let id: Int
    package var left: DiffLine?
    package var right: DiffLine?
    package var oldNumber: Int?
    package var newNumber: Int?

    package init(id: Int, left: DiffLine? = nil, right: DiffLine? = nil, oldNumber: Int? = nil, newNumber: Int? = nil) {
        self.id = id
        self.left = left
        self.right = right
        self.oldNumber = oldNumber
        self.newNumber = newNumber
    }

    package static func align(_ lines: [DiffLine]) -> [Self] {
        var rows: [Self] = []
        var old = 1
        var new = 1
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.kind == .deletion || line.kind == .addition {
                var removed: [DiffLine] = []
                var added: [DiffLine] = []
                while index < lines.count && (lines[index].kind == .deletion || lines[index].kind == .addition) {
                    if lines[index].kind == .deletion { removed.append(lines[index]) }
                    else { added.append(lines[index]) }
                    index += 1
                }
                for offset in 0..<max(removed.count, added.count) {
                    let left = offset < removed.count ? removed[offset] : nil
                    let right = offset < added.count ? added[offset] : nil
                    rows.append(Self(id: rows.count, left: left, right: right,
                                     oldNumber: left == nil ? nil : old, newNumber: right == nil ? nil : new))
                    if left != nil { old += 1 }
                    if right != nil { new += 1 }
                }
                continue
            }
            if line.kind == .hunk {
                let parts = line.text.split(separator: " ")
                if parts.count >= 3 {
                    old = Int(parts[1].dropFirst().split(separator: ",")[0]) ?? old
                    new = Int(parts[2].dropFirst().split(separator: ",")[0]) ?? new
                }
            }
            if line.kind == .gap, let gap = line.gap {
                old += gap.count ?? 0
                new = gap.start + (gap.count ?? 0)
            }
            let numbered = line.kind == .context
            rows.append(Self(id: rows.count, left: line, right: line,
                             oldNumber: numbered ? old : nil, newNumber: numbered ? new : nil))
            if numbered { old += 1; new += 1 }
            index += 1
        }
        return rows
    }
}
