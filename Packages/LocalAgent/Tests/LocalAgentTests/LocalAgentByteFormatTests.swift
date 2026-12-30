import XCTest
@testable import LocalAgent

final class LocalAgentByteFormatTests: LocalAgentTestCase {
    /// The transfer file is AES-256-CTR of the bytes and the reference carries the SHA-256 of the plain bytes. The
    /// vector comes from `openssl enc -aes-256-ctr`, so a change on either side of the socket shows here.
    func testTransferFileFormatIsPinned() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-format-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { FileManager.default.removeIfPresent(at: root) }
        let sealed: [UInt8] = [0x11, 0xcf, 0xfd, 0x00, 0x2b, 0xeb, 0x30, 0x68, 0x6e, 0xa0, 0x97, 0xe0, 0xd3, 0x27, 0xd2, 0xf4, 0xd5, 0xdd, 0x82, 0xe4, 0xac, 0x5e, 0x49]
        let name = "00112233445566778899aabbccddeeff"
        try Data(sealed).write(to: root.appendingPathComponent(name))
        let ref = LocalAgentTransferRef(name: name, bytes: sealed.count, sha256: "bd7cababd9c3c0f801ff4913eef46ff2b139804278920ebbe8b82561bcef42ea", key: Data((0 ..< 32).map { UInt8(clamping: $0) }), iv: Data((32 ..< 48).map { UInt8(clamping: $0) }))
        XCTAssertEqual(try LocalAgentTransferFolder(url: root).data(ref, limit: 1024).get(), Data("pinned transfer format\n".utf8))
    }

    /// A reader that claims more bytes than it was asked for must fail the transfer and leave no file.
    func testAPayloadReaderThatReturnsTooMuchFailsTheTransfer() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-format-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { FileManager.default.removeIfPresent(at: root) }
        for returned in [11, Int.max, 0, -1] {
            let payload = LocalAgentPayload(count: 10) { _, _, _ in returned }
            XCTAssertNil(payload.data())
            XCTAssertNil(payload.base64())
            XCTAssertNil(LocalAgentTransferFolder(url: root).write(payload))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    /// Reads of every size give the same events as one read of all bytes.
    func testLinesDoNotDependOnTheReadSize() {
        let text = "\n{\"n\":\"a\"}\r\n\nnot json\n{\"n\":\"b\"}\n[1]\n{\"n\":\"" + String(repeating: "c", count: 90) + "\"}\n{\"n\":\"unfinished"
        let bytes = Data(text.utf8)
        for size in 1 ... bytes.count {
            let reader = LocalAgentLineReader()
            var seen: [String] = []
            var at = 0
            while at < bytes.count {
                let end = min(at + size, bytes.count)
                reader.feed(bytes[at ..< end]) { seen.append($0["n"] as? String ?? "?") }
                at = end
            }
            XCTAssertEqual(seen, ["a", "b", String(repeating: "c", count: 90)], "read size \(size)")
        }
    }

    func testLinesSplitAcrossReadsArriveWholeAndInOrder() {
        let reader = LocalAgentLineReader()
        var seen: [String] = []
        let feed = { (text: String) in
            reader.feed(Data(text.utf8)) { seen.append($0["n"] as? String ?? "?") }
        }
        feed("{\"n\":\"a")
        feed("b")
        feed("\"}\n{\"n\":\"c\"}\n\n{\"n\":")
        XCTAssertEqual(seen, ["ab", "c"])
        feed("\"d\"}\n{\"n\":\"e\"}")
        XCTAssertEqual(seen, ["ab", "c", "d"])
        feed("\n")
        XCTAssertEqual(seen, ["ab", "c", "d", "e"])
    }
}
