import Darwin
import Foundation

/// One menu bar app per user, even when launched from different build folders.
public final class AppInstanceLock {
    private let descriptor: Int32

    public convenience init?() throws {
        try self.init(in: URL.applicationSupportDirectory.appendingPathComponent("SnapClip", isDirectory: true))
    }

    /// Returns nil only when another instance already holds the lock.
    init?(in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent(".instance.lock").path
        let flags = O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW
        let fd = open(path, flags, 0o600)
        guard fd >= 0 else {
            let code = errno
            if code == EWOULDBLOCK { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        descriptor = fd
    }

    deinit {
        // Keep the file in place so concurrent launches always lock the same inode.
        close(descriptor)
    }
}
