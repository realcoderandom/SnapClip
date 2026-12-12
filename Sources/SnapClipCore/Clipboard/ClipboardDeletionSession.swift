import Foundation
import Observation

/// One undo window for clipboard history and Settings. Keep only batch handles
/// here; the writer owns the contents of every staged row until undo or expiry.
@MainActor
@Observable
public final class ClipboardDeletionSession {
    public enum Failure: Equatable, Sendable { case deletion, undo, finalize }

    private let store: ClipboardStore
    private let window: Duration
    private var confirmed: ClipboardDeletionBatch?
    private var queued: ClipboardDeletionBatch?
    private var undoID: UUID?
    @ObservationIgnored private var deadline: ContinuousClock.Instant?
    @ObservationIgnored private var timer: Task<Void, Never>?
    private var stopped = false

    @ObservationIgnored public var onDiscard: (@MainActor ([String]) -> Void)?
    @ObservationIgnored public var onFailure: (@MainActor (Failure) -> Void)?
    public private(set) var pendingRemovalCount = 0
    public private(set) var revision = 0
    public private(set) var undoToken = 0

    public var isUndoing: Bool { undoID != nil }
    public var canUndo: Bool { !stopped && !isUndoing && (queued != nil || confirmed != nil) }
    public var pending: ClipboardDeletionBatch? {
        guard !isUndoing, queued == nil || queued?.id == confirmed?.id else { return nil }
        return confirmed
    }

    public init(store: ClipboardStore, window: Duration = .seconds(8)) {
        self.store = store
        self.window = window
    }

    public func remove(ids: Set<UUID>?, unpinnedOnly: Bool) {
        guard !stopped, ids?.isEmpty != true, unpinnedOnly || ids != nil else { return }
        if queued == nil, !isUndoing, let deadline, deadline <= ContinuousClock.now { finalize() }
        timer?.cancel()
        // Allocate on submission, not completion. Fast repeat deletes may all
        // arrive before the first writer callback. Undo always seals its group.
        let previous = queued ?? confirmed
        let batch = ClipboardDeletionBatch(
            ids: ids, unpinnedOnly: unpinnedOnly, extending: previous?.id == undoID ? nil : previous
        )
        queued = batch
        pendingRemovalCount += 1
        store.enqueueDeletion(ids: ids, batch: batch) { [weak self] result in
            guard let self else { return }
            pendingRemovalCount -= 1
            if pendingRemovalCount == 0 { queued = nil }
            switch result {
            case .success(var added?):
                if let prior = confirmed, prior.id == added.id {
                    added.count += prior.count
                } else {
                    finalize()
                }
                confirmed = added
                deadline = ContinuousClock.now + window
                revision &+= 1
            case .success(nil):
                break
            case .failure:
                onFailure?(.deletion)
            }
            scheduleExpiry()
        }
    }

    public func undo() {
        guard canUndo, let batch = queued ?? confirmed else { return }
        if queued == nil, let deadline, deadline <= ContinuousClock.now {
            finalize()
            return
        }
        timer?.cancel()
        undoID = batch.id
        revision &+= 1
        // Submit immediately to the same FIFO as the deletes. Their callbacks
        // precede ours even when a subsequent delete is already in flight.
        store.enqueueUndo(batch) { [weak self] result in
            guard let self else { return }
            undoID = nil
            switch result {
            case .success(let files):
                onDiscard?(files)
                if confirmed?.id == batch.id {
                    confirmed = nil
                    deadline = nil
                    undoToken &+= 1
                }
            case .failure:
                if confirmed?.id == batch.id { deadline = ContinuousClock.now + window }
                onFailure?(.undo)
            }
            revision &+= 1
            scheduleExpiry()
        }
    }

    private func scheduleExpiry() {
        guard !stopped, queued == nil, !isUndoing, let deadline else { return }
        timer?.cancel()
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.finalize()
        }
    }

    private func finalize() {
        guard let batch = confirmed else { return }
        timer?.cancel()
        confirmed = nil
        deadline = nil
        revision &+= 1
        store.enqueueFinalize(batch) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let files):
                onDiscard?(files)
                revision &+= 1
            case .failure:
                onFailure?(.finalize)
            }
        }
    }

    public func finish() async {
        stopped = true
        timer?.cancel()
        await store.waitForPendingChanges()
        finalize()
        await store.finishPendingChanges()
    }
}
