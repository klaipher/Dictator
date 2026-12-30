public import Foundation
import struct Synchronization.Mutex

public struct AIAssistantProjectBubble: Equatable {
    public typealias Resolve = (String, @escaping (Result<AIAssistantProjectBubble, AIAssistantProjectBubble.Failure>) -> Void) -> Void

    public struct Failure: Error, Equatable {
        public let message: String

        public init(_ message: String) {
            self.message = message
        }
    }

    public let name: String
    public let entry: String
    public let files: [String: String]

    public static let wait: TimeInterval = 30

    public init(name: String, entry: String, files: [String: String]) {
        self.name = name
        self.entry = entry
        self.files = files
    }

    static func resolve(_ project: String, with handler: Resolve?) -> Result<AIAssistantProjectBubble, Failure> {
        guard let handler else {
            return .failure(Failure("Telegram can't show add-on projects in this chat right now"))
        }
        let done = DispatchSemaphore(value: 0)
        let outcome = Mutex(LocalAgentHandOff<Result<AIAssistantProjectBubble, Failure>?>(nil))
        let run = {
            handler(project) { result in
                let answer = LocalAgentHandOff(Optional(result))
                outcome.withLock { outcome in
                    if outcome.value == nil {
                        outcome = answer
                        done.signal()
                    }
                }
            }
        }
        if Thread.isMainThread {
            run()
            let deadline = Date(timeIntervalSinceNow: wait)
            while Date() < deadline {
                let waiting = outcome.withLock { $0.value == nil }
                guard waiting else { break }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            }
        } else {
            let work = LocalAgentHandOff(run)
            DispatchQueue.main.async { work.value() }
            _ = done.wait(timeout: .now() + wait)
        }
        return outcome.withLock { $0 }.value ?? .failure(Failure("Telegram didn't prepare the project in time; try again"))
    }
}
