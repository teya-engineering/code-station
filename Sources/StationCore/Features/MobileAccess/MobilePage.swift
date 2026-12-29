import Foundation

package enum MobilePage {
    package static var data: Data {
        read("mobile-session", extension: "html") ?? Data("Mobile session page is missing.".utf8)
    }

    // Only the files named here are ever served, so a path cannot reach anything else in
    // the bundle. The station scene is a smaller copy of the one the Mac draws, sized for
    // the band at the top of the phone's list.
    package static func resource(_ path: String) -> LANResource? {
        let file: (name: String, ext: String, type: String)
        switch path {
        case "/assets/mobile-session.css": file = ("mobile-session", "css", "text/css; charset=utf-8")
        case "/assets/mobile-session.js": file = ("mobile-session", "js", "text/javascript; charset=utf-8")
        case "/assets/scene-valley.jpg": file = ("mobile-scene-valley", "jpg", "image/jpeg")
        case "/assets/scene-midnight.jpg": file = ("mobile-scene-midnight", "jpg", "image/jpeg")
        case "/assets/sora.ttf": file = ("mobile-sora", "ttf", "font/ttf")
        default: return nil
        }
        guard let data = read(file.name, extension: file.ext) else { return nil }
        return LANResource(data: data, contentType: file.type)
    }

    private static func read(_ name: String, extension ext: String) -> Data? {
        guard let url = CoreResources.bundle.url(forResource: name, withExtension: ext) else { return nil }
        return try? Data(contentsOf: url)
    }
}
