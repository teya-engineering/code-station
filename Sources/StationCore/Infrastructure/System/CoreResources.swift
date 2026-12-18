import Foundation

// The engine's own files: the page a phone loads and the site defaults a build carries.
// An installed app keeps this bundle in `Contents/Resources`, and SwiftPM's own
// `Bundle.module` only looks beside the executable and at the path it was built at, so
// the app's copy is tried first.
package enum CoreResources {
    package static let bundle: Bundle = {
        if let url = Bundle.main.resourceURL?.appendingPathComponent(bundleName),
           let bundle = Bundle(url: url) {
            return bundle
        }
        #if os(Linux)
        // station-engine copied somewhere without its bundle. Bundle.module would stop the
        // process here, so the files read as missing instead, which every reader handles.
        return Bundle.main
        #else
        return Bundle.module
        #endif
    }()

    private static let bundleName = "MenuBarApp_StationCore.bundle"
}
