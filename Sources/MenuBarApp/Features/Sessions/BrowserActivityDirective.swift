import Foundation
import StationCore

enum BrowserActivityDirective {
    static func title(in line: String) -> String? {
        guard case .attributes(let attributes) = TranscriptDirective.read(line, named: "browser-complete"),
              let title = attributes["title"],
              !title.isBlank, !title.contains(where: \.isNewline) else { return nil }
        return title.trimmed
    }

    // A directive arrives as text chunks. Keep its unfinished syntax out of the prose
    // until the title is whole. Closed but malformed directives stay readable as prose.
    static func isIncomplete(_ line: String) -> Bool {
        TranscriptDirective.read(line, named: "browser-complete") == .incomplete
    }
}
