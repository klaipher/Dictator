import AppKit
import XCTest
import LocalAgent

private final class CoverageRootView: NSView {
    var elements: [NSObject] = []

    override func isAccessibilityElement() -> Bool {
        return false
    }

    override func accessibilityChildren() -> [Any]? {
        return elements
    }
}

final class LocalAgentUICoverageTests: LocalAgentTestCase {
    private var _window: NSWindow?
    private var window: NSWindow { get throws { try XCTUnwrap(_window) } }
    private var _root: CoverageRootView?
    private var root: CoverageRootView { get throws { try XCTUnwrap(_root) } }
    override func setUpWithError() throws {
        try super.setUpWithError()
        _window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        try window.isReleasedWhenClosed = false
        _root = CoverageRootView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        try window.contentView?.addSubview(try root)
    }

    override func tearDownWithError() throws {
        try root.removeFromSuperview()
        try window.close()
        _window = nil
        _root = nil
        try super.tearDownWithError()
    }

    private func element(_ role: NSAccessibility.Role, label: String?) throws -> NSAccessibilityElement {
        let element = NSAccessibilityElement()
        element.setAccessibilityRole(role)
        element.setAccessibilityLabel(label)
        element.setAccessibilityElement(true)
        element.setAccessibilityEnabled(true)
        element.setAccessibilityParent(try root)
        return element
    }

    @MainActor func testLabeledControlsAreFullyAccessible() throws {
        try root.elements = [element(.staticText, label: "Notifications"), element(.button, label: "Done"), element(.checkBox, label: "Show previews")]
        XCTAssertTrue(LocalAgentUIControl.isFullyAccessible(try root, screen: ["SettingsUI.NotificationSettingsController"]))
    }

    @MainActor func testAnUnlabeledButtonBreaksCoverage() throws {
        try root.elements = [element(.button, label: "Done"), element(.button, label: nil)]
        XCTAssertFalse(LocalAgentUIControl.isFullyAccessible(try root, screen: ["SettingsUI.NotificationSettingsController"]))
    }

    @MainActor func testBlankRowsDoNotBreakCoverage() throws {
        try root.elements = [element(.button, label: "Done"), element(.row, label: nil), element(.cell, label: nil)]
        XCTAssertTrue(LocalAgentUIControl.isFullyAccessible(try root, screen: ["SettingsUI.NotificationSettingsController"]))
    }

    @MainActor func testAFieldWithOnlyAPlaceholderCounts() throws {
        let field = try element(.textField, label: nil)
        field.setAccessibilityPlaceholderValue("Search")
        try root.elements = [element(.button, label: "Done"), field]
        XCTAssertNil(LocalAgentUIControl.coverageGap(try root, screen: ["SettingsUI.NotificationSettingsController"]))
    }

    @MainActor func testTextOnlyIsNotADropTarget() throws {
        try root.elements = [element(.staticText, label: "Nothing to press here")]
        XCTAssertFalse(LocalAgentUIControl.isFullyAccessible(try root, screen: ["SettingsUI.AboutController"]))
    }

    @MainActor func testProtectedScreensAreNotFullyAccessible() throws {
        try root.elements = [element(.button, label: "Send")]
        XCTAssertFalse(LocalAgentUIControl.isFullyAccessible(try root, screen: ["WalletUI.WalletController"]))
    }

    @MainActor func testDetachedViewsAreNotFullyAccessible() throws {
        try root.elements = [element(.button, label: "Done")]
        try root.removeFromSuperview()
        XCTAssertFalse(LocalAgentUIControl.isFullyAccessible(try root, screen: []))
    }
}
