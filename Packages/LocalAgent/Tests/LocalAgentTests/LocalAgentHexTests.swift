import XCTest
@testable import LocalAgent

final class LocalAgentHexTests: XCTestCase {
    // Digests name files on disk, so the text must stay the one `String(format: "%02x")` wrote.
    func testHexMatchesTwoLowercaseDigitsAByte() {
        let bytes = (0 ... 255).map { UInt8(clamping: $0) }
        XCTAssertEqual(bytes.localAgentHex(), bytes.map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(Data([0, 1, 0x0f, 0xa0, 0xff]).localAgentHex(), "00010fa0ff")
        XCTAssertEqual(Data().localAgentHex(), "")
    }
}
