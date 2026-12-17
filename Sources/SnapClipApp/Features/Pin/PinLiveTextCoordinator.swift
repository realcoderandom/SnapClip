import AppKit
import SnapClipCore
// Xcode 16's VisionKit lacks Sendable on ImageAnalysis. Only the main actor
// consumes the result and installs it on the overlay.
@preconcurrency import VisionKit

@MainActor
protocol PinLiveTextHost: AnyObject {
    var item: PinItem { get }
    var isLiveTextHovered: Bool { get }
    func installLiveText(_ overlay: ImageAnalysisOverlayView?)
    func selectionChanged(_ selected: Bool)
    func liveTextUnavailable(failed: Bool, manual: Bool)
}

/// Share one analysis layer across the floating windows. Neither the analyzer
/// nor the layer is created until a deliberate hover or menu command.
@MainActor
final class PinLiveTextCoordinator: ImageAnalysisOverlayViewDelegate {
    private let queue = PinLiveTextQueue()
    private weak var owner: PinLiveTextHost?
    private var overlay: ImageAnalysisOverlayView?
    private var formattedText: String?
    private var analyzer: ImageAnalyzer?
    private var expiry: Task<Void, Never>?
    private var pressure: DispatchSourceMemoryPressure?

    func request(_ host: PinLiveTextHost, manual: Bool) {
        guard ImageAnalyzer.isSupported else { return }
        if owner === host {
            expiry?.cancel()
            if manual {
                queue.cancelAll()
                overlay?.selectableItemsHighlighted = true
            }
            if !host.isLiveTextHovered { expireWhenIdle() }
            return
        }
        queue.request(id: host.item.id, manual: manual) { [weak self, weak host] in
            guard let self, !Task.isCancelled else { return }
            guard let item = host?.item, let image = item.image else {
                host?.liveTextUnavailable(failed: true, manual: self.queue.isManual)
                return
            }
            guard self.queue.isManual || host?.isLiveTextHovered == true else { return }
            self.observePressure()
            let analyzer = self.analyzer ?? ImageAnalyzer()
            self.analyzer = analyzer
            do {
                // Analyze the same final, already redacted pixels used to draw the pin.
                let analysis = try await analyzer.analyze(image, orientation: item.imageOrientation, configuration: .init([.text]))
                guard !Task.isCancelled else { return }
                // A menu request can upgrade an automatic scan while VisionKit is working.
                guard analysis.hasResults(for: .text) else {
                    host?.liveTextUnavailable(failed: false, manual: self.queue.isManual)
                    return
                }
                let layout = item.imageOrientation == .up
                    ? await OCRCodeLayout.liveText(analysis.transcript, image: image) : nil
                guard !Task.isCancelled, let host else { return }
                self.detachOverlay()
                self.formattedText = layout
                let view = self.overlay ?? ImageAnalysisOverlayView(frame: .zero)
                self.overlay = view
                self.owner = host
                view.delegate = self
                view.isSupplementaryInterfaceHidden = true
                view.preferredInteractionTypes = .textSelection
                view.analysis = analysis
                host.installLiveText(view)
                view.selectableItemsHighlighted = self.queue.isManual
                if !host.isLiveTextHovered { self.expireWhenIdle() }
            } catch {
                if !Task.isCancelled { host?.liveTextUnavailable(failed: true, manual: self.queue.isManual) }
            }
        }
    }

    func selectedText(in view: ImageAnalysisOverlayView) -> String {
        let selected = view.selectedText
        guard view === overlay, let formattedText else { return selected }
        return PinTextSelection.copyText(
            selected: selected, ranges: view.selectedRanges, in: view.text, formatted: formattedText
        )
    }

    func leave(_ host: PinLiveTextHost) {
        queue.cancel(id: host.item.id, includingManual: false)
        if owner === host { expireWhenIdle() }
    }

    func close(_ host: PinLiveTextHost) {
        queue.cancel(id: host.item.id)
        if owner === host { detachOverlay() }
        if owner == nil { overlay = nil }
    }

    func releaseResources() {
        queue.cancelAll()
        detachOverlay()
        overlay = nil
        analyzer = nil
        pressure?.cancel()
        pressure = nil
    }

    private func observePressure() {
        guard pressure == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.releaseResources() }
        }
        source.resume()
        pressure = source
    }

    private func expireWhenIdle() {
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, let self, self.owner?.isLiveTextHovered != true,
                  self.overlay?.hasActiveTextSelection != true else { return }
            self.detachOverlay()
            self.overlay = nil
        }
    }

    private func detachOverlay() {
        expiry?.cancel()
        expiry = nil
        formattedText = nil
        overlay?.delegate = nil
        overlay?.resetSelection()
        overlay?.analysis = nil
        overlay?.removeFromSuperview()
        owner?.installLiveText(nil)
        owner = nil
    }

    // The SwiftUI image fills the entire pin, including during a resize.
    func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect {
        CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    func overlayView(
        _ overlayView: ImageAnalysisOverlayView, shouldBeginAt point: CGPoint,
        forAnalysisType analysisType: ImageAnalysisOverlayView.InteractionTypes
    ) -> Bool {
        overlayView.hasText(at: point) || overlayView.hasActiveTextSelection
    }

    func textSelectionDidChange(_ overlayView: ImageAnalysisOverlayView) {
        guard overlayView === overlay else { return }
        owner?.selectionChanged(overlayView.hasActiveTextSelection)
        if !overlayView.hasActiveTextSelection, owner?.isLiveTextHovered == false { expireWhenIdle() }
    }
}
