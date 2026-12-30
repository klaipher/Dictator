import XCTest
@testable import LocalAgent

final class LocalAgentLockPolicyTests: LocalAgentTestCase {
    private var _suiteName: String?
    private var suiteName: String { get throws { try XCTUnwrap(_suiteName) } }
    private var _defaults: UserDefaults?
    private var defaults: UserDefaults { get throws { try XCTUnwrap(_defaults) } }
    override func setUpWithError() throws {
        try super.setUpWithError()
        _suiteName = "LocalAgentLockPolicyTests-\(UUID().uuidString)"
        _defaults = UserDefaults(suiteName: try suiteName)
    }

    override func tearDownWithError() throws {
        try defaults.removePersistentDomain(forName: try suiteName)
        _defaults = nil
        try super.tearDownWithError()
    }

    private func access(passcode: Bool?, screen: Bool, passcodeLocked: Bool = false, strict: Bool = false) -> LocalAgentAccessLock {
        return LocalAgentLockPolicy.access(passcodeEnabled: passcode, screenLocked: screen, passcodeLocked: passcodeLocked, locksWithScreen: strict)
    }

    func testScreenLockWithoutPasscodeKeepsAccessByDefault() {
        XCTAssertEqual(access(passcode: false, screen: true), .open)
    }

    func testScreenLockWithPasscodeClosesAccess() {
        XCTAssertEqual(access(passcode: true, screen: true), .locked)
    }

    func testStrictSettingClosesAccessOnScreenLockWithoutPasscode() {
        XCTAssertEqual(access(passcode: false, screen: true, strict: true), .locked)
        XCTAssertEqual(access(passcode: true, screen: true, strict: true), .locked)
    }

    func testStrictSettingDoesNotLockAnUnlockedMac() {
        XCTAssertEqual(access(passcode: false, screen: false, strict: true), .open)
        XCTAssertEqual(access(passcode: true, screen: false, strict: true), .open)
    }

    func testPasscodeLockAlwaysClosesAccess() {
        for passcode in [nil, false, true] as [Bool?] {
            for screen in [false, true] {
                for strict in [false, true] {
                    XCTAssertEqual(access(passcode: passcode, screen: screen, passcodeLocked: true, strict: strict), .locked, "passcode \(String(describing: passcode)) screen \(screen) strict \(strict)")
                }
            }
        }
    }

    func testUnknownPasscodeStateFailsClosed() {
        XCTAssertEqual(access(passcode: nil, screen: false), .pending)
        XCTAssertEqual(access(passcode: nil, screen: false, strict: true), .pending)
        XCTAssertEqual(access(passcode: nil, screen: true), .locked)
        XCTAssertEqual(access(passcode: nil, screen: true, strict: true), .locked)
    }

    func testEveryCombinationMatchesTheRule() {
        for passcode in [nil, false, true] as [Bool?] {
            for screen in [false, true] {
                for passcodeLocked in [false, true] {
                    for strict in [false, true] {
                        let expected: LocalAgentAccessLock
                        if passcodeLocked || (screen && (passcode != false || strict)) {
                            expected = .locked
                        } else if passcode == nil {
                            expected = .pending
                        } else {
                            expected = .open
                        }
                        XCTAssertEqual(access(passcode: passcode, screen: screen, passcodeLocked: passcodeLocked, strict: strict), expected)
                    }
                }
            }
        }
    }

    func testTransitionsWithoutPasscode() {
        XCTAssertEqual(access(passcode: nil, screen: true), .locked)
        XCTAssertEqual(access(passcode: false, screen: true), .open)
        XCTAssertEqual(access(passcode: true, screen: true), .locked)
        XCTAssertEqual(access(passcode: false, screen: true), .open)
        XCTAssertEqual(access(passcode: false, screen: true, strict: true), .locked)
        XCTAssertEqual(access(passcode: false, screen: false, strict: true), .open)
    }

    func testTransitionsWithPasscode() {
        XCTAssertEqual(access(passcode: true, screen: false), .open)
        XCTAssertEqual(access(passcode: true, screen: true), .locked)
        XCTAssertEqual(access(passcode: true, screen: true, passcodeLocked: true), .locked)
        XCTAssertEqual(access(passcode: true, screen: false, passcodeLocked: true), .locked)
        XCTAssertEqual(access(passcode: true, screen: false), .open)
        XCTAssertEqual(access(passcode: false, screen: true, passcodeLocked: true), .locked)
    }

    func testSettingIsOffByDefault() throws {
        XCTAssertFalse(LocalAgentLockPolicy.locksWithScreen(in: try defaults))
    }

    func testSettingPersistsAndAnnouncesOnlyChanges() throws {
        var posted = 0
        let observer = NotificationCenter.default.addObserver(forName: LocalAgentLockPolicy.didChange, object: nil, queue: nil) { _ in
            posted += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        LocalAgentLockPolicy.setLocksWithScreen(true, in: try defaults)
        XCTAssertTrue(LocalAgentLockPolicy.locksWithScreen(in: try defaults))
        XCTAssertTrue(LocalAgentLockPolicy.locksWithScreen(in: try XCTUnwrap(UserDefaults(suiteName: suiteName))))
        LocalAgentLockPolicy.setLocksWithScreen(true, in: try defaults)
        XCTAssertEqual(posted, 1)
        LocalAgentLockPolicy.setLocksWithScreen(false, in: try defaults)
        XCTAssertFalse(LocalAgentLockPolicy.locksWithScreen(in: try defaults))
        XCTAssertEqual(posted, 2)
    }

    func testSettingIgnoresAMalformedValue() throws {
        try defaults.set("yes", forKey: LocalAgentLockPolicy.locksWithScreenKey)
        XCTAssertFalse(LocalAgentLockPolicy.locksWithScreen(in: try defaults))
    }
}
