import Dispatch
import XCTest
@testable import LocalAgent

final class LocalAgentCallbackResultTests: XCTestCase {
    func testWaitReturnsTheReplyFromAnotherQueue() {
        let reply = LocalAgentCallbackResult<Bool>()
        DispatchQueue.global().async {
            reply.complete(false)
        }

        XCTAssertEqual(reply.wait { $0.wait(timeout: .now() + 5) == .success }, false)
        XCTAssertFalse(reply.isReady)
    }

    func testCallbackAfterTimeoutCannotReopenTheResult() {
        let reply = LocalAgentCallbackResult<String>()

        XCTAssertNil(reply.wait { $0.wait(timeout: .now()) == .success })
        reply.complete("late reply")

        XCTAssertFalse(reply.isReady)
        XCTAssertNil(reply.take())
    }

    func testTakingWithoutAReplyClosesTheResult() {
        let reply = LocalAgentCallbackResult<Bool>()

        XCTAssertNil(reply.take())
        reply.complete(true)

        XCTAssertFalse(reply.isReady)
        XCTAssertNil(reply.take())
    }

    func testOnlyTheFirstReplyIsAvailable() {
        let reply = LocalAgentCallbackResult<String>()
        reply.complete("first reply")
        reply.complete("duplicate reply")

        XCTAssertTrue(reply.isReady)
        XCTAssertEqual(reply.take(), "first reply")
        XCTAssertNil(reply.take())
    }

    func testRejectedWaitDiscardsACompletedReply() {
        let reply = LocalAgentCallbackResult<Bool>()
        reply.complete(true)

        XCTAssertNil(reply.wait { _ in false })
        XCTAssertNil(reply.take())
    }
}
