import Foundation

/// Scope results to a single find operation. Revisiting the same query or opening
/// another document must not make an earlier operation current again.
public struct ClipboardReaderSearch {
    public struct Request: Equatable, Sendable {
        public let query: String
        private let id = UUID()

        fileprivate init(query: String) { self.query = query }
    }

    public private(set) var request: Request
    public private(set) var isPending: Bool
    public private(set) var matches: [NSRange] = []
    public private(set) var index = 0

    public init(query: String) {
        request = Request(query: query)
        isPending = !query.isEmpty
    }

    public mutating func update(_ query: String) {
        if request.query != query { self = Self(query: query) }
    }

    public mutating func finish(_ ranges: [NSRange], for request: Request) -> NSRange? {
        guard !Task.isCancelled, isPending, self.request == request else { return nil }
        matches = ranges
        isPending = false
        return matches.first
    }

    public mutating func step(by delta: Int) -> NSRange? {
        guard !matches.isEmpty else { return nil }
        index = (index + matches.count + delta % matches.count) % matches.count
        return matches[index]
    }
}
