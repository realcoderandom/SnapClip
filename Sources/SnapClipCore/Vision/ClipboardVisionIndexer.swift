import Foundation

/// Serial, low-priority background indexer used ONLY when the user explicitly
/// opts into `.automaticBackground` clipboard image indexing.
///
/// Guarantees:
/// - Concurrency is strictly 1 (never spawns unbounded parallel Vision tasks).
/// - Deduplicates queued IDs and skips items that already have cached OCR/QR metadata.
/// - Guards against tiny icons and huge images in background mode.
/// - Supports immediate cancellation when switching back to `.manual` or deleting items.
@MainActor
public final class ClipboardVisionIndexer {
    public struct Limits: Sendable {
        public let minSidePixels: Int
        public let maxPixelCount: Int
        public let maxQueueDepth: Int

        public init(
            minSidePixels: Int = 24,
            maxPixelCount: Int = 16_000_000,
            maxQueueDepth: Int = 24
        ) {
            self.minSidePixels = minSidePixels
            self.maxPixelCount = maxPixelCount
            self.maxQueueDepth = maxQueueDepth
        }
    }

    private struct Job {
        let itemID: UUID
        let imageData: Data
    }

    public typealias Analyzer = @Sendable (Data) async throws -> VisionAnalysisResult
    public typealias CompletionHandler = @MainActor (UUID, VisionAnalysisResult) -> Void

    private let limits: Limits
    private let analyzer: Analyzer
    private let onComplete: CompletionHandler

    private var queue: [Job] = []
    private var queuedIDs: Set<UUID> = []
    private var activeItemID: UUID?
    private var workerTask: Task<Void, Never>?

    public var pendingCount: Int {
        queue.count + (activeItemID == nil ? 0 : 1)
    }

    public init(
        visionService: VisionRecognitionService = VisionRecognitionService(),
        limits: Limits = Limits(),
        onComplete: @escaping CompletionHandler
    ) {
        self.limits = limits
        self.analyzer = { data in
            try await visionService.analyze(imageData: data, priority: .utility)
        }
        self.onComplete = onComplete
    }

    public init(
        limits: Limits = Limits(),
        analyzer: @escaping Analyzer,
        onComplete: @escaping CompletionHandler
    ) {
        self.limits = limits
        self.analyzer = analyzer
        self.onComplete = onComplete
    }

    @discardableResult
    public func enqueue(item: ClipboardItem, imageData: Data) -> Bool {
        guard item.kind == .image, !imageData.isEmpty else { return false }
        guard !item.hasVisionMetadata else { return false }
        guard isEligibleForBackgroundIndexing(width: item.imageWidth, height: item.imageHeight) else {
            return false
        }
        guard activeItemID != item.id, !queuedIDs.contains(item.id) else {
            return false
        }

        if queue.count >= limits.maxQueueDepth {
            let dropped = queue.removeFirst()
            queuedIDs.remove(dropped.itemID)
        }

        queue.append(Job(itemID: item.id, imageData: imageData))
        queuedIDs.insert(item.id)
        startWorkerIfNeeded()
        return true
    }

    public func cancel(itemID: UUID) {
        if queuedIDs.remove(itemID) != nil {
            queue.removeAll { $0.itemID == itemID }
        }
        if activeItemID == itemID {
            workerTask?.cancel()
            workerTask = nil
            activeItemID = nil
            startWorkerIfNeeded()
        }
    }

    public func cancelAll() {
        queue.removeAll()
        queuedIDs.removeAll()
        activeItemID = nil
        workerTask?.cancel()
        workerTask = nil
    }

    private func isEligibleForBackgroundIndexing(width: Int?, height: Int?) -> Bool {
        guard let width, let height else { return true }
        guard width >= limits.minSidePixels, height >= limits.minSidePixels else {
            return false
        }
        let pixelCount = Int64(width) * Int64(height)
        return pixelCount <= Int64(limits.maxPixelCount)
    }

    private func startWorkerIfNeeded() {
        guard workerTask == nil, !queue.isEmpty else { return }

        workerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled, !self.queue.isEmpty {
                let job = self.queue.removeFirst()
                self.queuedIDs.remove(job.itemID)
                self.activeItemID = job.itemID

                let analyzer = self.analyzer
                let result = try? await analyzer(job.imageData)

                let wasCancelled = Task.isCancelled || self.activeItemID != job.itemID
                if self.activeItemID == job.itemID {
                    self.activeItemID = nil
                }

                guard !wasCancelled else { break }

                if let result {
                    self.onComplete(job.itemID, result)
                }

                await Task.yield()
            }

            if !Task.isCancelled {
                self.workerTask = nil
            }
        }
    }
}
