import XCTest
import Foundation
@testable import LocalAgent

private final class Flag {
    private let lock = NSLock()
    private var events = 0

    func hit() {
        lock.lock()
        events += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}

private func bindSocket(at path: String) -> Int32 {
    unlink(path)
    let server = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: path.utf8)
        raw[path.utf8.count] = 0
    }
    let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    XCTAssertEqual(bound, 0)
    XCTAssertEqual(Darwin.listen(server, 4), 0)
    return server
}

private func eventually(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() {
            return true
        }
        usleep(5000)
    }
    return condition()
}

final class LocalAgentSocketWatcherTests: LocalAgentTestCase {
    private let root = (NSTemporaryDirectory() as NSString).appendingPathComponent("la-watch-\(UUID().uuidString.prefix(8))")

    override func setUp() {
        super.setUp()
        attempt("create a folder") { try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true) }
    }

    override func tearDown() {
        FileManager.default.removeIfPresent(atPath: root)
        super.tearDown()
    }

    func testReportsTheSocketAppearingAndDisappearing() {
        let path = (root as NSString).appendingPathComponent("agent.sock")
        let present = Flag()
        let absent = Flag()
        let watcher = LocalAgentSocketWatcher(path: path, changed: {
            if LocalAgentSocketWatcher.isSocket(path) {
                present.hit()
            } else {
                absent.hit()
            }
        })
        watcher.start()
        XCTAssertTrue(eventually { absent.count == 1 })
        XCTAssertEqual(watcher.watchedDirectory, root)
        let server = bindSocket(at: path)
        XCTAssertTrue(eventually { present.count >= 1 })
        close(server)
        unlink(path)
        XCTAssertTrue(eventually { absent.count >= 2 })
        let again = bindSocket(at: path)
        defer {
            close(again)
            unlink(path)
        }
        XCTAssertTrue(eventually { present.count >= 2 })
        watcher.cancel()
    }

    func testWatchesTheNearestExistingDirectoryUntilTheSocketDirectoryAppears() throws {
        let directory = (root as NSString).appendingPathComponent("AH/n")
        let path = (directory as NSString).appendingPathComponent("agent.sock")
        let present = Flag()
        let watcher = LocalAgentSocketWatcher(path: path, changed: {
            if LocalAgentSocketWatcher.isSocket(path) {
                present.hit()
            }
        })
        watcher.start()
        XCTAssertTrue(eventually { watcher.watchedDirectory == self.root })
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        XCTAssertTrue(eventually { watcher.watchedDirectory == directory })
        let server = bindSocket(at: path)
        defer {
            close(server)
            unlink(path)
        }
        XCTAssertTrue(eventually { present.count >= 1 })
        watcher.cancel()
    }

    func testFollowsASocketDirectoryThatIsRemovedAndCreatedAgain() throws {
        let directory = (root as NSString).appendingPathComponent("AgentHarness")
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = (directory as NSString).appendingPathComponent("agent.sock")
        let present = Flag()
        let watcher = LocalAgentSocketWatcher(path: path, changed: {
            if LocalAgentSocketWatcher.isSocket(path) {
                present.hit()
            }
        })
        watcher.start()
        XCTAssertTrue(eventually { watcher.watchedDirectory == directory })
        try FileManager.default.removeItem(atPath: directory)
        XCTAssertTrue(eventually { watcher.watchedDirectory == self.root })
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        XCTAssertTrue(eventually { watcher.watchedDirectory == directory })
        let server = bindSocket(at: path)
        defer {
            close(server)
            unlink(path)
        }
        XCTAssertTrue(eventually { present.count >= 1 })
        watcher.cancel()
    }

    func testIsQuietWhileNothingChangesAndAfterCancel() {
        let path = (root as NSString).appendingPathComponent("agent.sock")
        let events = Flag()
        let watcher = LocalAgentSocketWatcher(path: path, changed: {
            events.hit()
        })
        watcher.start()
        XCTAssertTrue(eventually { events.count == 1 })
        usleep(300_000)
        XCTAssertEqual(events.count, 1)
        watcher.cancel()
        XCTAssertTrue(eventually { watcher.watchedDirectory == nil })
        let server = bindSocket(at: path)
        defer {
            close(server)
            unlink(path)
        }
        usleep(200_000)
        XCTAssertEqual(events.count, 1)
    }

    func testAWatcherThatIsDroppedStopsWatching() {
        let path = (root as NSString).appendingPathComponent("agent.sock")
        let events = Flag()
        weak var weakWatcher: LocalAgentSocketWatcher?
        autoreleasepool {
            let watcher = LocalAgentSocketWatcher(path: path, changed: {
                events.hit()
            })
            weakWatcher = watcher
            watcher.start()
            XCTAssertTrue(eventually { events.count == 1 })
        }
        XCTAssertTrue(eventually { weakWatcher == nil })
        let server = bindSocket(at: path)
        defer {
            close(server)
            unlink(path)
        }
        usleep(200_000)
        XCTAssertEqual(events.count, 1)
    }

    private func deniedFileSystem(_ calls: Flag, code: Int32, onStat: Bool = false) -> LocalAgentSocketWatcher.FileSystem {
        return LocalAgentSocketWatcher.FileSystem(stat: { path, info in
            calls.hit()
            if onStat {
                errno = code
                return -1
            }
            return LocalAgentSocketWatcher.FileSystem.live.stat(path, info)
        }, open: { _ in
            calls.hit()
            errno = code
            return -1
        })
    }

    func testStopsRetryingWhenOpeningTheDirectoryIsDenied() {
        for code in [EPERM, EACCES] {
            let path = (root as NSString).appendingPathComponent("agent.sock")
            let calls = Flag()
            let events = Flag()
            let watcher = LocalAgentSocketWatcher(path: path, fileSystem: deniedFileSystem(calls, code: code), retryDelay: 0.02, changed: {
                events.hit()
            })
            watcher.start()
            XCTAssertTrue(eventually { events.count == 1 })
            let settled = calls.count
            usleep(300_000)
            XCTAssertEqual(calls.count, settled)
            XCTAssertEqual(events.count, 1)
            XCTAssertNil(watcher.watchedDirectory)
            watcher.cancel()
        }
    }

    func testStopsRetryingWhenStatIsDenied() {
        let path = (root as NSString).appendingPathComponent("agent.sock")
        let calls = Flag()
        let watcher = LocalAgentSocketWatcher(path: path, fileSystem: deniedFileSystem(calls, code: EPERM, onStat: true), retryDelay: 0.02, changed: {})
        watcher.start()
        XCTAssertTrue(eventually { calls.count >= 1 })
        usleep(100_000)
        let settled = calls.count
        usleep(300_000)
        XCTAssertEqual(calls.count, settled)
        watcher.cancel()
    }

    func testAnExplicitStartTriesAgainAfterAccessWasDenied() {
        let path = (root as NSString).appendingPathComponent("agent.sock")
        let calls = Flag()
        let watcher = LocalAgentSocketWatcher(path: path, fileSystem: deniedFileSystem(calls, code: EPERM), retryDelay: 0.02, changed: {})
        watcher.start()
        XCTAssertTrue(eventually { calls.count >= 2 })
        usleep(100_000)
        let settled = calls.count
        watcher.start()
        XCTAssertTrue(eventually { calls.count > settled })
        watcher.cancel()
    }

    func testAMissingDirectoryKeepsRetryingAtTheRetryDelayWithoutSpinning() {
        let missing = LocalAgentSocketWatcher.FileSystem(stat: { _, _ in
            errno = ENOENT
            return -1
        }, open: { _ in
            errno = ENOENT
            return -1
        })
        let events = Flag()
        let watcher = LocalAgentSocketWatcher(path: "/nowhere/x/agent.sock", fileSystem: missing, retryDelay: 0.1, changed: {
            events.hit()
        })
        watcher.start()
        XCTAssertTrue(eventually { events.count >= 1 })
        usleep(550_000)
        XCTAssertGreaterThanOrEqual(events.count, 3)
        XCTAssertLessThanOrEqual(events.count, 8)
        watcher.cancel()
    }
}
