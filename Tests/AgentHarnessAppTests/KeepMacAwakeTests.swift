import IOKit.pwr_mgt
import XCTest
@testable import AgentHarnessApp

@MainActor
final class KeepMacAwakeTests: XCTestCase {
    private var _defaults: UserDefaults?
    private var defaults: UserDefaults { get throws { try XCTUnwrap(_defaults) } }
    private var _suite: String?
    private var suite: String { get throws { try XCTUnwrap(_suite) } }
    private var _client: TestPowerAssertionClient?
    private var client: TestPowerAssertionClient { get throws { try XCTUnwrap(_client) } }
    private var messages: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        _suite = "KeepMacAwakeTests.\(UUID().uuidString)"
        _defaults = UserDefaults(suiteName: try suite)
        _client = TestPowerAssertionClient()
        messages = []
    }

    override func tearDownWithError() throws {
        try defaults.removePersistentDomain(forName: try suite)
        _defaults = nil
        _client = nil
        try super.tearDownWithError()
    }

    private func keeper() throws -> KeepMacAwake {
        return KeepMacAwake(defaults: try defaults, client: try client, log: { [weak self] in self?.messages.append($0) })
    }

    func testDefaultsToOffWithoutCreatingAnAssertion() throws {
        let awake = try keeper()
        awake.refresh()
        XCTAssertFalse(awake.isEnabled)
        XCTAssertEqual(try client.created, 0)
        XCTAssertTrue(try client.live.isEmpty)
    }

    func testOnHoldsOneAssertionAcrossRepeatedRefreshes() throws {
        let awake = try keeper()
        awake.setEnabled(true)
        awake.setEnabled(true)
        for _ in 0..<10 {
            awake.refresh()
        }
        XCTAssertTrue(awake.isEnabled)
        XCTAssertEqual(try client.created, 1)
        XCTAssertEqual(try client.live.count, 1)
        XCTAssertTrue(try client.reasons.first?.contains("Dictator") == true)
        XCTAssertTrue(try defaults.bool(forKey: KeepMacAwake.key))
    }

    func testOffReleasesTheAssertionAndPersistsTheChoice() throws {
        let awake = try keeper()
        awake.setEnabled(true)
        awake.setEnabled(false)
        awake.refresh()
        XCTAssertFalse(awake.isEnabled)
        XCTAssertEqual(try client.released, [1])
        XCTAssertTrue(try client.live.isEmpty)
        XCTAssertFalse(try defaults.bool(forKey: KeepMacAwake.key))
        XCTAssertTrue(messages.contains("keep Mac awake: on"))
        XCTAssertTrue(messages.contains("keep Mac awake: off"))
    }

    func testRepeatedTogglesNeverLeakOrHoldMoreThanOneAssertion() throws {
        let awake = try keeper()
        for _ in 0..<100 {
            awake.setEnabled(true)
            awake.setEnabled(true)
            awake.refresh()
            awake.setEnabled(false)
            awake.setEnabled(false)
        }
        XCTAssertEqual(try client.created, 100)
        XCTAssertEqual(try client.released.count, 100)
        XCTAssertEqual(try client.maximumLive, 1)
        XCTAssertTrue(try client.live.isEmpty)
    }

    func testQuitReleasesWithoutChangingTheSavedChoiceOrReacquiring() throws {
        let awake = try keeper()
        awake.setEnabled(true)
        awake.stop()
        awake.stop()
        awake.refresh()
        awake.setEnabled(true)
        XCTAssertEqual(try client.released, [1])
        XCTAssertEqual(try client.created, 1)
        XCTAssertTrue(try client.live.isEmpty)
        XCTAssertTrue(try defaults.bool(forKey: KeepMacAwake.key))
    }

    func testDeinitReleasesTheAssertion() throws {
        var awake: KeepMacAwake? = try keeper()
        weak let weakAwake = awake
        awake?.setEnabled(true)
        awake = nil
        XCTAssertNil(weakAwake)
        XCTAssertEqual(try client.released, [1])
        XCTAssertTrue(try client.live.isEmpty)
    }

    func testPersistedChoiceIsAppliedImmediatelyAtLaunch() throws {
        let first = try keeper()
        first.setEnabled(true)
        first.stop()
        let launched = try keeper()
        XCTAssertTrue(launched.isEnabled)
        XCTAssertEqual(try client.created, 2)
        XCTAssertEqual(try client.live.count, 1)
        XCTAssertEqual(try client.maximumLive, 1)
    }

    func testLostAssertionIsRecreatedOnce() throws {
        let awake = try keeper()
        awake.setEnabled(true)
        try client.live.remove(1)
        awake.refresh()
        awake.refresh()
        XCTAssertEqual(try client.created, 2)
        XCTAssertEqual(try client.live, [2])
        XCTAssertEqual(try client.maximumLive, 1)
        XCTAssertTrue(messages.contains { $0.contains("lost") })
    }

    func testMissingAssertionWithBadArgumentIsRecreated() throws {
        let awake = try keeper()
        awake.setEnabled(true)
        try client.live.remove(1)
        try client.missingStatus = kIOReturnBadArgument
        awake.refresh()
        XCTAssertEqual(try client.live, [2])
        XCTAssertEqual(try client.maximumLive, 1)
    }

    func testInactiveAssertionIsReleasedBeforeItIsRecreated() throws {
        let awake = try keeper()
        awake.setEnabled(true)
        try client.inactive.insert(1)
        awake.refresh()
        XCTAssertEqual(try client.released, [1])
        XCTAssertEqual(try client.live, [2])
        XCTAssertEqual(try client.maximumLive, 1)
    }

    func testCreationFailureIsLoggedAndRetried() throws {
        let awake = try keeper()
        try client.createStatus = kIOReturnError
        awake.setEnabled(true)
        XCTAssertTrue(try client.live.isEmpty)
        XCTAssertTrue(awake.isEnabled)
        XCTAssertTrue(try defaults.bool(forKey: KeepMacAwake.key))
        XCTAssertTrue(messages.contains { $0.contains("create") && $0.contains("failed") && $0.contains("\(kIOReturnError)") })
        try client.createStatus = kIOReturnSuccess
        awake.refresh()
        XCTAssertEqual(try client.live.count, 1)
    }

    func testReleaseFailureIsLoggedAndRetriedWhileOff() throws {
        let awake = try keeper()
        awake.setEnabled(true)
        try client.releaseStatus = kIOReturnError
        awake.setEnabled(false)
        XCTAssertEqual(try client.live, [1])
        XCTAssertTrue(messages.contains { $0.contains("release") && $0.contains("failed") && $0.contains("\(kIOReturnError)") })
        try client.releaseStatus = kIOReturnSuccess
        awake.refresh()
        XCTAssertTrue(try client.live.isEmpty)
    }

    func testFailedReleaseCannotCreateASecondAssertion() throws {
        let awake = try keeper()
        awake.setEnabled(true)
        try client.inactive.insert(1)
        try client.releaseStatus = kIOReturnError
        awake.refresh()
        awake.setEnabled(false)
        awake.setEnabled(true)
        XCTAssertEqual(try client.created, 1)
        XCTAssertEqual(try client.live, [1])
        try client.releaseStatus = kIOReturnSuccess
        awake.refresh()
        XCTAssertEqual(try client.live, [2])
        XCTAssertEqual(try client.maximumLive, 1)
    }

    func testQuitReleaseFailureCanRetryWithoutReacquiring() throws {
        let awake = try keeper()
        awake.setEnabled(true)
        try client.releaseStatus = kIOReturnError
        awake.stop()
        try client.releaseStatus = kIOReturnSuccess
        awake.refresh()
        XCTAssertTrue(try client.live.isEmpty)
        XCTAssertEqual(try client.created, 1)
    }
}

private final class TestPowerAssertionClient: PowerAssertionClient {
    var live: Set<IOPMAssertionID> = []
    var inactive: Set<IOPMAssertionID> = []
    var created = 0
    var maximumLive = 0
    var released: [IOPMAssertionID] = []
    var reasons: [String] = []
    var createStatus = kIOReturnSuccess
    var releaseStatus = kIOReturnSuccess
    var missingStatus = kIOReturnNotFound

    func create(reason: String) -> (status: IOReturn, id: IOPMAssertionID) {
        reasons.append(reason)
        guard createStatus == kIOReturnSuccess else { return (createStatus, 0) }
        created += 1
        let id = IOPMAssertionID(created)
        live.insert(id)
        maximumLive = max(maximumLive, live.count)
        return (kIOReturnSuccess, id)
    }

    func isActive(_ id: IOPMAssertionID) -> Bool {
        return live.contains(id) && !inactive.contains(id)
    }

    func release(_ id: IOPMAssertionID) -> IOReturn {
        guard releaseStatus == kIOReturnSuccess else { return releaseStatus }
        guard live.remove(id) != nil else { return missingStatus }
        released.append(id)
        return kIOReturnSuccess
    }
}
