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

    private enum JobSource: Sendable {
        case fileURL(URL)
        case data(Data)
    }

    private struct Job {
        let itemID: UUID
        let source: JobSource
    }

    public typealias Analyzer = @Sendable (Data) async throws -> VisionAnalysisResult
    public typealias FileAnalyzer = @Sendable (URL) async throws -> VisionAnalysisResult
    public typealias CompletionHandler = @MainActor (UUID, VisionAnalysisResult) -> Void

    private let limits: Limits
    private let dataAnalyzer: Analyzer
    private let fileAnalyzer: FileAnalyzer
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
        self.dataAnalyzer = { data in
            try await visionService.analyze(imageData: data, work: .clipboardIndex, priority: .utility)
        }
        self.fileAnalyzer = { url in
            try await visionService.analyze(imageURL: url, work: .clipboardIndex, priority: .utility)
        }
        self.onComplete = onComplete
    }

    public init(
        limits: Limits = Limits(),
        analyzer: @escaping Analyzer,
        onComplete: @escaping CompletionHandler
    ) {
        self.limits = limits
        self.dataAnalyzer = analyzer
        self.fileAnalyzer = { url in
            let data = try Data(contentsOf: url)
            return try await analyzer(data)
        }
        self.onComplete = onComplete
    }

    public init(
        limits: Limits = Limits(),
        fileAnalyzer: @escaping FileAnalyzer,
        onComplete: @escaping CompletionHandler
    ) {
        self.limits = limits
        self.fileAnalyzer = fileAnalyzer
        self.dataAnalyzer = { data in
            try await VisionRecognitionService().analyze(imageData: data, work: .clipboardIndex, priority: .utility)
        }
        self.onComplete = onComplete
    }

    /// Enqueues an image stored on disk without holding raw image bytes in memory.
    @discardableResult
    public func enqueue(item: ClipboardItem, imageURL: URL) -> Bool {
        enqueueJob(item: item, source: .fileURL(imageURL))
    }

    @discardableResult
    public func enqueue(item: ClipboardItem, imageData: Data) -> Bool {
        guard !imageData.isEmpty else { return false }
        return enqueueJob(item: item, source: .data(imageData))
    }

    private func enqueueJob(item: ClipboardItem, source: JobSource) -> Bool {
        guard item.kind == .image else { return false }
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

        queue.append(Job(itemID: item.id, source: source))
        queuedIDs.insert(item.id)
        startWorkerIfNeeded()
        return true
    }

    public func cancel(itemID: UUID) {
        if queuedIDs.remove(itemID) != nil {
            queue.removeAll { $0.itemID == itemID }
        }
        if activeItemID == itemID {
            activeItemID = nil
            workerTask?.cancel()
        }
    }

    public func cancelAll() {
        queue.removeAll()
        queuedIDs.removeAll()
        activeItemID = nil
        workerTask?.cancel()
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
            // Cancelling hides the job immediately, but its analyzer may still hold a
            // decoded image. Keep the worker slot until the awaited call has returned.
            defer {
                self.workerTask = nil
                self.startWorkerIfNeeded()
            }
            while !Task.isCancelled, !self.queue.isEmpty {
                let job = self.queue.removeFirst()
                self.queuedIDs.remove(job.itemID)
                self.activeItemID = job.itemID

                let result: VisionAnalysisResult?
                switch job.source {
                case .fileURL(let url):
                    let fileAnalyzer = self.fileAnalyzer
                    result = try? await fileAnalyzer(url)
                case .data(let data):
                    let dataAnalyzer = self.dataAnalyzer
                    result = try? await dataAnalyzer(data)
                }

                self.activeItemID = nil
                guard !Task.isCancelled else { break }

                if let result {
                    self.onComplete(job.itemID, result)
                }

                await Task.yield()
            }
        }
    }
}
