import XCTest
@testable import HarnessCore

final class PrivateFilesTests: XCTestCase {
    private var _root: URL?
    private var root: URL { get throws { try XCTUnwrap(_root) } }
    override func setUpWithError() throws {
        _root = FileManager.default.temporaryDirectory.appendingPathComponent("private-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    }

    override func tearDownWithError() throws {
        FileManager.default.removeIfPresent(at: try root)
    }

    private func mode(_ url: URL) -> Int? {
        return ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber)?.intValue
    }

    func testPrepareClosesTheDataFolderToOtherUsers() throws {
        XCTAssertEqual(mode(try root), 0o755)
        try HarnessPaths(root: root).prepare()
        XCTAssertEqual(mode(try root), 0o700)
    }

    func testAnExistingJournalAndItsRotatedCopyBecomePrivate() throws {
        let url = try root.appendingPathComponent("journal.log")
        FileManager.default.createFile(atPath: url.path, contents: Data("old\n".utf8), attributes: [.posixPermissions: 0o644])
        FileManager.default.createFile(atPath: Journal.previous(url).path, contents: Data("older\n".utf8), attributes: [.posixPermissions: 0o644])
        let journal = Journal(url: url)
        XCTAssertEqual(mode(url), 0o600)
        XCTAssertEqual(mode(Journal.previous(url)), 0o600)
        withExtendedLifetime(journal) {}
    }

    func testANewJournalAndTheOneItRotatesAwayArePrivate() throws {
        let url = try root.appendingPathComponent("journal.log")
        FileManager.default.createFile(atPath: url.path, contents: Data(repeating: 0x61, count: 64), attributes: [.posixPermissions: 0o644])
        let journal = Journal(url: url, maxBytes: 8)
        XCTAssertEqual(mode(url), 0o600)
        XCTAssertEqual(mode(Journal.previous(url)), 0o600)
        XCTAssertEqual((try? Data(contentsOf: Journal.previous(url)))?.count, 64)
        withExtendedLifetime(journal) {}
    }
}
