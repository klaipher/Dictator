public import Foundation
import Localization
import struct Synchronization.Mutex

public final class AXAgentRateLimiter: Sendable {
    public let limit: Int
    public let window: TimeInterval
    public let failureLimit: Int
    public let cooldown: TimeInterval

    private struct State {
        var times: [TimeInterval] = []
        var failures = 0
        var blockedUntil: TimeInterval = 0
    }
    private let state = Mutex(State())

    public init(limit: Int = 30, window: TimeInterval = 300, failureLimit: Int = 4, cooldown: TimeInterval = 60) {
        self.limit = limit
        self.window = window
        self.failureLimit = failureLimit
        self.cooldown = cooldown
    }

    public func admit(now: TimeInterval = Date().timeIntervalSince1970) -> String? {
        return state.withLock { state -> String? in
            if now < state.blockedUntil {
                return L.axAgent.rateLimiterActionsPaused(Int(ceil(state.blockedUntil - now)))
            }
            state.times = state.times.filter { now - $0 < window }
            guard state.times.count < limit else {
                return L.axAgent.rateLimiterActionLimitReached(limit, Int(window / 60))
            }
            state.times.append(now)
            return nil
        }
    }

    public func record(success: Bool, now: TimeInterval = Date().timeIntervalSince1970) {
        state.withLock { state in
            if success {
                state.failures = 0
                return
            }
            state.failures += 1
            if state.failures >= failureLimit {
                state.failures = 0
                state.blockedUntil = now + cooldown
            }
        }
    }
}
