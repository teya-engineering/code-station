#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

// C calls that types here shadow with methods of the same name, such as `close` or
// `kill`. Naming them through this enum reaches the C call on a Mac and on Linux alike,
// where it would otherwise have to name `Darwin` or `Glibc`.
package enum POSIX {
    @discardableResult
    package static func close(_ descriptor: Int32) -> Int32 {
        #if canImport(Darwin)
        Darwin.close(descriptor)
        #else
        Glibc.close(descriptor)
        #endif
    }

    @discardableResult
    package static func kill(_ process: pid_t, _ signal: Int32) -> Int32 {
        #if canImport(Darwin)
        Darwin.kill(process, signal)
        #else
        Glibc.kill(process, signal)
        #endif
    }

    package static func read(_ descriptor: Int32, _ buffer: UnsafeMutableRawPointer?, _ count: Int) -> Int {
        #if canImport(Darwin)
        Darwin.read(descriptor, buffer, count)
        #else
        Glibc.read(descriptor, buffer, count)
        #endif
    }

    package static func write(_ descriptor: Int32, _ buffer: UnsafeRawPointer?, _ count: Int) -> Int {
        #if canImport(Darwin)
        Darwin.write(descriptor, buffer, count)
        #else
        Glibc.write(descriptor, buffer, count)
        #endif
    }

    package static func open(_ path: String, _ flags: Int32, _ mode: mode_t) -> Int32 {
        #if canImport(Darwin)
        Darwin.open(path, flags, mode)
        #else
        Glibc.open(path, flags, mode)
        #endif
    }

    package static func poll(_ descriptors: UnsafeMutablePointer<pollfd>, _ count: Int, _ timeout: Int32) -> Int32 {
        #if canImport(Darwin)
        Darwin.poll(descriptors, nfds_t(count), timeout)
        #else
        Glibc.poll(descriptors, nfds_t(count), timeout)
        #endif
    }

    package static func pipe(_ descriptors: UnsafeMutablePointer<Int32>) -> Int32 {
        #if canImport(Darwin)
        Darwin.pipe(descriptors)
        #else
        Glibc.pipe(descriptors)
        #endif
    }

    // Writing to a pipe whose reader has gone raises SIGPIPE, which ends the whole
    // process. A Mac can turn that off for one pipe. Linux cannot, so there it is turned
    // off for the process, and the write fails with EPIPE instead. Children start with
    // every signal reset, so they still get the usual SIGPIPE.
    package static func ignoreBrokenPipe(on descriptor: Int32) {
        #if canImport(Darwin)
        _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
        #else
        _ = brokenPipesIgnored
        #endif
    }

    #if !canImport(Darwin)
    private static let brokenPipesIgnored: Void = {
        _ = signal(SIGPIPE, SIG_IGN)
    }()
    #endif
}
