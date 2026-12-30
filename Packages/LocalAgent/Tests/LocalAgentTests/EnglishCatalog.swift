import Foundation
import Localization
import XCTest
@testable import LocalAgent

enum EnglishCatalog {
    private static let installed: Void = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("local-agent-english-\(UUID().uuidString)")
        attempt("create a folder") { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        attempt("create a link") { try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("en-catalog.lproj"), withDestinationURL: root.appendingPathComponent("Telegram-Mac/en.lproj")) }
        setEnglishCatalogCopyDirectory(directory)
    }()

    static func install() {
        _ = installed
    }
}

class LocalAgentTestCase: XCTestCase {
    override class var defaultTestSuite: XCTestSuite {
        EnglishCatalog.install()
        return super.defaultTestSuite
    }

    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    override func invokeTest() {
        // Independent of subclass setUp overrides that skip super.setUp().
        let previous = LocalAgentAppGroup.source
        LocalAgentAppGroup.source = { "group.test.agent" }
        super.invokeTest()
        LocalAgentAppGroup.source = previous
    }
}
