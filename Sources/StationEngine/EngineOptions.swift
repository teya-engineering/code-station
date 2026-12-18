import Foundation

// What `station-engine` was asked to do on its command line.
struct EngineOptions: Equatable {
    // Folders to add as projects before the engine starts. The store keeps them, so a
    // later start does not need them again.
    var projects: [String] = []
    // The port to listen on. Without one the engine keeps the port it had last time, so
    // a tunnel set up for it keeps working.
    var port: Int?
    var showsHelp = false

    struct Failure: Error, Equatable {
        let message: String
    }

    static let usage = """
        Usage: station-engine [--project PATH]... [--port PORT]

        Runs Code Station's session engine with no app. It listens on 127.0.0.1 only;
        connect from Code Station on a Mac through an SSH tunnel to this machine.

          --project PATH   Add a folder as a project. Repeat for more than one.
          --port PORT      Listen on this port instead of the one used last time.
          --help           Show this help.
        """

    init(arguments: some Sequence<String>, currentDirectory: String = FileManager.default.currentDirectoryPath) throws {
        var remaining = Array(arguments)[...]
        while let argument = remaining.popFirst() {
            switch argument {
            case "--help", "-h":
                showsHelp = true
            case "--project":
                guard let path = remaining.popFirst(), !path.isEmpty else {
                    throw Failure(message: "--project needs a folder.")
                }
                projects.append(Self.absolute(path, from: currentDirectory))
            case "--port":
                guard let text = remaining.popFirst(), let port = Int(text), (1...65_535).contains(port) else {
                    throw Failure(message: "--port needs a number from 1 to 65535.")
                }
                self.port = port
            default:
                throw Failure(message: "Unknown option: \(argument)")
            }
        }
    }

    // A relative path is taken from where the command was run, as a shell user expects,
    // and a leading ~ is the home folder, for a path that was quoted past the shell.
    private static func absolute(_ path: String, from directory: String) -> String {
        if path == "~" || path.hasPrefix("~/") {
            return FileManager.default.homeDirectoryForCurrentUser.path + path.dropFirst()
        }
        let url = path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : URL(fileURLWithPath: directory).appendingPathComponent(path)
        return url.standardizedFileURL.path
    }
}
