import Foundation

/// One Bin Man per data folder. Two copies writing the same kerb and history would each save over
/// the other's changes, and two lorries could set off at once on bin day.
///
/// An exclusive `flock` on `<data folder>/instance.lock`, held for the life of the process (the
/// kernel lets go if it crashes). The file holds the owner's pid so a second launch can bring the
/// first one forward. Different data folders (a `--data-dir` test instance beside the real app)
/// don't get in each other's way.
public final class InstanceLock: @unchecked Sendable {
    public static let fileName = "instance.lock"

    private let fd: Int32
    public let url: URL

    private init(fd: Int32, url: URL) {
        self.fd = fd
        self.url = url
    }

    public enum Outcome {
        case acquired(InstanceLock)
        /// Another process holds it; its pid when it wrote one.
        case heldBy(pid_t?)
        /// The folder couldn't be used at all (read-only, missing permissions). The app carries on
        /// without the guard rather than refuse to start.
        case unavailable(String)
    }

    public static func acquire(in directory: URL) -> Outcome {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return .unavailable(error.localizedDescription)
        }
        let url = directory.appendingPathComponent(fileName)
        let fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o644)
        guard fd >= 0 else { return .unavailable(String(cString: strerror(errno))) }
        // It's about to be emptied and written: only ever our own plain file, never what a link
        // (either kind) left in its place leads to.
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1, st.st_uid == getuid() else {
            close(fd)
            return .unavailable("\(fileName) isn't Bin Man's own file")
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let failure = errno
            let pid = readPID(fd)
            close(fd)
            return failure == EWOULDBLOCK ? .heldBy(pid) : .unavailable(String(cString: strerror(failure)))
        }
        let text = "\(getpid())\n"
        _ = ftruncate(fd, 0)
        _ = text.withCString { pwrite(fd, $0, strlen($0), 0) }
        return .acquired(InstanceLock(fd: fd, url: url))
    }

    private static func readPID(_ fd: Int32) -> pid_t? {
        var buffer = [UInt8](repeating: 0, count: 32)
        let n = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, 0) }
        guard n > 0 else { return nil }
        let text = String(decoding: buffer[0..<n], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return pid_t(text)
    }

    /// Lets go early (tests). Otherwise the lock lasts as long as the process.
    public func release() {
        flock(fd, LOCK_UN)
        close(fd)
    }
}
