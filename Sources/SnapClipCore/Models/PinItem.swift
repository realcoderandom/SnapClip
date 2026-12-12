import CoreGraphics
import Foundation

public enum PinContent: Sendable {
    case image(data: Data, pixelSize: CGSize)
    case cgImage(CGImage)
    case text(String)
}

public struct PinItem: Identifiable, Sendable {
    public let id: UUID
    public let content: PinContent
    public let createdAt: Date
    public let title: String
    public let initialScreenRect: CGRect?

    public init(
        id: UUID = UUID(),
        content: PinContent,
        createdAt: Date = Date(),
        title: String = L10n.text("model.pin", "贴图"),
        initialScreenRect: CGRect? = nil
    ) {
        self.id = id
        self.content = content
        self.createdAt = createdAt
        self.title = title
        self.initialScreenRect = initialScreenRect
    }
}
