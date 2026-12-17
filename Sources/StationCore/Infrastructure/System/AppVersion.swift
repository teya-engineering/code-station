import Foundation

package struct AppUpdateRelease: Codable, Equatable, Sendable {
    package let version: String
    package let pageURL: URL
    // The signed image and the checksum published beside it. Optional so a release cached
    // by an older build still reads back; without them the update is only a link.
    package var downloadURL: URL?
    package var checksumURL: URL?

    package init(version: String, pageURL: URL, downloadURL: URL? = nil, checksumURL: URL? = nil) {
        self.version = version
        self.pageURL = pageURL
        self.downloadURL = downloadURL
        self.checksumURL = checksumURL
    }

    package var canInstall: Bool { downloadURL != nil }
}

package struct AppVersion: Comparable, Equatable, Sendable {
    package let display: String

    private let components: [Int]

    package init?(_ value: String) {
        var version = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if version.first == "v" || version.first == "V" {
            version.removeFirst()
        }
        let pieces = version.split(separator: ".", omittingEmptySubsequences: false)
        guard !pieces.isEmpty else { return nil }

        let components = pieces.compactMap { piece -> Int? in
            guard !piece.isEmpty, piece.allSatisfy(\.isNumber) else { return nil }
            return Int(piece)
        }
        guard components.count == pieces.count else { return nil }

        display = version
        self.components = components
    }

    package static func == (left: Self, right: Self) -> Bool {
        compare(left.components, right.components) == 0
    }

    package static func < (left: Self, right: Self) -> Bool {
        compare(left.components, right.components) < 0
    }

    private static func compare(_ left: [Int], _ right: [Int]) -> Int {
        for index in 0..<max(left.count, right.count) {
            let leftPart = index < left.count ? left[index] : 0
            let rightPart = index < right.count ? right[index] : 0
            if leftPart != rightPart { return leftPart < rightPart ? -1 : 1 }
        }
        return 0
    }
}
