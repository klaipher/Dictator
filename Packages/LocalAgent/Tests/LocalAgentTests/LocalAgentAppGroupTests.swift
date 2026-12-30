import XCTest
import Foundation
@testable import LocalAgent

final class LocalAgentAppGroupTests: LocalAgentTestCase {
    private func withSource(_ value: Any?, _ body: () -> Void) {
        let previous = LocalAgentAppGroup.source
        LocalAgentAppGroup.source = { value }
        body()
        LocalAgentAppGroup.source = previous
    }

    func testResolveTrimsAndRejectsEmpty() {
        XCTAssertNil(LocalAgentAppGroup.resolve(nil))
        XCTAssertNil(LocalAgentAppGroup.resolve(""))
        XCTAssertNil(LocalAgentAppGroup.resolve("  \n"))
        XCTAssertNil(LocalAgentAppGroup.resolve(42))
        XCTAssertEqual(LocalAgentAppGroup.resolve(" 6N38VWS5BX.ru.keepcoder.Telegram "), "6N38VWS5BX.ru.keepcoder.Telegram")
    }

    func testClientIsDisabledWithoutTheKey() {
        withSource(nil) {
            XCTAssertNil(LocalAgentClient.appGroup)
            if LocalAgentClient.harnessHomeOverride == nil {
                XCTAssertFalse(LocalAgentClient.isEnabled)
                XCTAssertTrue(LocalAgentClient.socketCandidates.isEmpty)
                XCTAssertEqual(LocalAgentClient.defaultSocketPath, "")
            }
        }
        withSource("6N38VWS5BX.ru.keepcoder.Telegram") {
            XCTAssertEqual(LocalAgentClient.appGroup, "6N38VWS5BX.ru.keepcoder.Telegram")
            XCTAssertTrue(LocalAgentClient.isEnabled)
            XCTAssertFalse(LocalAgentClient.socketCandidates.isEmpty)
        }
    }

    func testWatcherDoesNothingWhenDisabled() {
        let calls = NSLock()
        let count = LocalAgentGuarded(0)
        let fs = LocalAgentSocketWatcher.FileSystem(stat: { _, _ in calls.lock(); count.value += 1; calls.unlock(); return -1 }, open: { _ in calls.lock(); count.value += 1; calls.unlock(); return -1 })
        let watcher = LocalAgentSocketWatcher(path: NSTemporaryDirectory() + "x/agent.sock", fileSystem: fs, retryDelay: 0.01, enabled: { false }, changed: {})
        watcher.start()
        Thread.sleep(forTimeInterval: 0.2)
        calls.lock()
        XCTAssertEqual(count.value, 0)
        calls.unlock()
    }

    func testActionServiceDoesNotStartWhenDisabled() {
        let service = LocalAgentActionService()
        service.enabled = { false }
        service.start(environment: FakeEnvironment(), account: "1", permissions: { LocalAgentPermissions() })
        XCTAssertNil(service.watchedSocketPath)
        XCTAssertFalse(service.isLoopRunning)
    }

    func testUsageCollectorDoesNotStartWhenDisabled() {
        var clients = 0
        let collector = LocalAgentUsageCollector(isLearning: { true }, makeClient: {
            clients += 1
            return LocalAgentClient(socketPath: "", requirement: nil)
        }, enabled: { false })
        collector.start()
        collector.recordChat(name: "A", type: .private)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(clients, 0)
    }

    func testAssistantServiceDoesNotPollWhenDisabled() {
        let lock = NSLock()
        var clients = 0
        let defaults = UserDefaults(suiteName: "agent-group-\(UUID().uuidString)") ?? .standard
        let service = AIAssistantService(defaults: defaults, passcodeGate: LocalAgentPasscodeGate(locked: false), makeClient: {
            lock.lock(); clients += 1; lock.unlock()
            return LocalAgentClient(socketPath: "", requirement: nil)
        })
        service.agentEnabled = { false }
        service.start()
        service.refresh()
        Thread.sleep(forTimeInterval: 2.5)
        service.stop()
        lock.lock()
        XCTAssertEqual(clients, 0)
        lock.unlock()
    }

    func testTestCaseSetsGroupEvenWhenSubclassSkipsSuperSetUp() {
        XCTAssertEqual(LocalAgentClient.appGroup, "group.test.agent")
    }
}
