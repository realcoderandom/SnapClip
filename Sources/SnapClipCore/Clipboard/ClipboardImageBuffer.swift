import Darwin
import Foundation

/// Shared by external copies and SnapClip captures. The budget covers queued
/// source bytes, including outstanding spill writes, not ImageIO's working set.
final class ClipboardImageBuffer: @unchecked Sendable {
    struct Stats: Sendable {
        var residentBytes = 0
        var peakResidentBytes = 0
        var pendingFiles = 0
        var pendingFileBytes = 0
        var spilledCount = 0
        var failedSpills = 0
        var deferredCount = 0
    }

    private let lock = NSLock()
    private var usage = Stats()
    private let targetBytes: Int
    private let hardLimit: Int
    private let fileLimit: Int
    private let directory: URL
    private let spillQueue = DispatchQueue(
        label: "SnapClip.clipboard.spill", qos: .userInitiated, autoreleaseFrequency: .workItem
    )

    init(
        targetBytes: Int = 16 * 1024 * 1024,
        hardLimit: Int = 32 * 1024 * 1024,
        fileLimit: Int = 256 * 1024 * 1024,
        directory: URL = FileManager.default.temporaryDirectory
    ) {
        precondition(targetBytes >= 0 && hardLimit >= targetBytes && fileLimit >= 0)
        self.targetBytes = targetBytes
        self.hardLimit = hardLimit
        self.fileLimit = fileLimit
        self.directory = directory
    }

    var stats: Stats { lock.withLock { usage } }

    func canAccept(_ bytes: Int) -> Bool {
        lock.withLock { fits(bytes) }
    }

    // An oversized single image must still make progress when the queue drains.
    private func fits(_ bytes: Int) -> Bool {
        usage.residentBytes == 0 || bytes <= hardLimit - usage.residentBytes
    }

    func stage(_ data: Data) -> Input? {
        let bytes = data.count
        let spill: Bool? = lock.withLock {
            guard fits(bytes) else {
                usage.deferredCount += 1
                return nil
            }
            usage.residentBytes += bytes
            usage.peakResidentBytes = max(usage.peakResidentBytes, usage.residentBytes)
            guard usage.residentBytes > targetBytes, usage.pendingFiles < 32,
                  bytes <= fileLimit - usage.pendingFileBytes else { return false }
            usage.pendingFiles += 1
            usage.pendingFileBytes += bytes
            return true
        }
        guard let spill else { return nil }
        return Input(data: data, buffer: self, spill: spill)
    }

    // The FIFO writer reads only after the spill queue has published its result.
    // Releasing the last reference also releases the reservation on error paths.
    final class Input: @unchecked Sendable {
        private let buffer: ClipboardImageBuffer
        private let ready = DispatchGroup()
        private var data: Data
        private var spilled = false

        fileprivate init(data: Data, buffer: ClipboardImageBuffer, spill: Bool) {
            self.data = data
            self.buffer = buffer
            if spill {
                buffer.spillQueue.async(group: ready) { [self] in
                    if let mapped = buffer.mapTemporaryCopy(self.data) {
                        self.data = mapped
                        spilled = true
                    }
                    buffer.lock.withLock {
                        if spilled {
                            buffer.usage.residentBytes -= self.data.count
                            buffer.usage.spilledCount += 1
                        } else {
                            // Keep the original bytes charged until the writer finishes.
                            buffer.usage.failedSpills += 1
                            buffer.usage.pendingFiles -= 1
                            buffer.usage.pendingFileBytes -= self.data.count
                        }
                    }
                }
            }
        }

        func read() -> Data {
            ready.wait()
            return data
        }

        deinit {
            buffer.lock.withLock {
                if spilled {
                    buffer.usage.pendingFiles -= 1
                    buffer.usage.pendingFileBytes -= data.count
                } else {
                    buffer.usage.residentBytes -= data.count
                }
            }
        }
    }

    // Create with mode 0600 and remove the directory entry before writing any
    // clipboard bytes. The mapping survives close and is reclaimed on exit.
    private func mapTemporaryCopy(_ data: Data) -> Data? {
        var name = Array(directory.appendingPathComponent("SnapClip-XXXXXX").path.utf8CString)
        let fd = mkostemp(&name, O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard unlink(name) == 0 else { return nil }
        do {
            try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
        } catch {
            return nil
        }
        guard let bytes = mmap(nil, data.count, PROT_READ, MAP_PRIVATE, fd, 0),
              bytes != MAP_FAILED else { return nil }
        return Data(bytesNoCopy: bytes, count: data.count, deallocator: .unmap)
    }
}
