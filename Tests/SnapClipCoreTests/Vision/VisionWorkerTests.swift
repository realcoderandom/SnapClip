import CoreGraphics
import Foundation
import os
import Testing
@testable import SnapClipCore

extension VisionRecognitionServiceTests {
    enum WorkerFailure: CaseIterable { case transport, timeout, recognition }

    /// Simulate only the failing process boundary. The fallback and retry use real Vision.
    private final class Worker: VisionWorkerProcess {
        let failure: WorkerFailure?
        let terminated: OSAllocatedUnfairLock<Bool>
        var alreadyFailed = false

        init(failure: WorkerFailure?, terminated: OSAllocatedUnfairLock<Bool>) {
            self.failure = failure
            self.terminated = terminated
        }

        func terminate() { terminated.withLock { $0 = true } }

        func analyze(
            _ image: CGImage, bitmap: VisionBitmap, work: VisionWork, maxDimension: Int
        ) throws -> VisionAnalysisResult {
            switch failure {
            case .transport: throw POSIXError(.EPIPE)
            case .timeout: throw POSIXError(.ETIMEDOUT)
            case .recognition where !alreadyFailed:
                alreadyFailed = true
                throw VisionProcess.RecognitionFailure(errorDescription: "recognition failed")
            default:
                return try VisionRecognitionService.performAnalysis(on: image, work: work, maxDimension: maxDimension)
            }
        }
    }

    @Test("A broken connection salvages the QR code. A failed scan never contaminates the next one",
          arguments: WorkerFailure.allCases)
    func recovery(failure: WorkerFailure) async throws {
        let initial = OSAllocatedUnfairLock<WorkerFailure?>(initialState: failure)
        let terminated = OSAllocatedUnfairLock(initialState: false)
        let service = VisionRecognitionService(workerExecutable: URL(fileURLWithPath: "/unused")) { _ in
            let problem = initial.withLock { value in
                defer { value = nil }
                return value
            }
            return Worker(failure: problem, terminated: terminated)
        }
        let ticket = try #require(makeQRCodeImage(payload: "ticket-4291"))
        switch failure {
        case .timeout:
            await #expect(throws: URLError(.timedOut)) { try await service.analyze(cgImage: ticket, mode: .qrCode) }
            #expect(terminated.withLock { $0 })
        case .recognition:
            await #expect(throws: VisionProcess.RecognitionFailure.self) {
                try await service.analyze(cgImage: ticket, mode: .qrCode)
            }
        case .transport:
            let recovered = try await service.analyze(cgImage: ticket, mode: .qrCode)
            #expect(recovered.barcodes.map(\.payload) == ["ticket-4291"])
        }
        let other = try #require(makeQRCodeImage(payload: "ticket-7506"))
        let next = try await service.analyze(cgImage: other, mode: .qrCode)
        #expect(next.barcodes.map(\.payload) == ["ticket-7506"])
    }
}
