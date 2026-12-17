import Foundation
import Testing
@testable import SnapClipCore

@Suite("App instance lock")
struct AppInstanceLockTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("SnapClipLock-\(UUID().uuidString)", isDirectory: true)

    @Test("Only one instance can run until the owner exits")
    func exclusiveAccess() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try withExtendedLifetime(try AppInstanceLock(in: directory)) { owner in
            #expect(owner != nil)
            let duplicate = try AppInstanceLock(in: directory)
            let independent = try AppInstanceLock(in: directory.appendingPathComponent("other"))
            #expect(duplicate == nil)
            #expect(independent != nil)
        }
        #expect(try AppInstanceLock(in: directory) != nil)
    }

    @Test("A lock file symlink reports an error and leaves its target alone")
    func rejectsSymlink() throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let history = directory.appendingPathComponent("history.sqlite")
        let marker = Data("history".utf8)
        try marker.write(to: history)
        try files.createSymbolicLink(at: directory.appendingPathComponent(".instance.lock"), withDestinationURL: history)
        #expect(throws: POSIXError.self) { try AppInstanceLock(in: directory) }
        #expect(try Data(contentsOf: history) == marker)
    }
}
