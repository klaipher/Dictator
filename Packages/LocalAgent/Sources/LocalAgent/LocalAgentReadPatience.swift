import Foundation
import struct Synchronization.Mutex

// `lock` guards `spent`.
final class LocalAgentReadPatience: @unchecked Sendable {
    static let remembered = 512

    private let lock = Mutex(())
    private var spent: [String: Date] = [:]
    let rest: TimeInterval

    init(rest: TimeInterval = 600) {
        self.rest = rest
    }

    func allows(_ key: String, now: Date = Date()) -> Bool {
        return lock.withLock { _ in
            guard let at = spent[key] else {
                return true
            }
            let passed = now.timeIntervalSince(at)
            guard passed < 0 || passed >= rest else {
                return false
            }
            spent.removeValue(forKey: key)
            return true
        }
    }

    func ranOut(_ key: String, now: Date = Date()) {
        lock.withLock { _ in
            if let at = spent[key], now.timeIntervalSince(at) >= 0, now.timeIntervalSince(at) < rest {
                return
            }
            if spent.count >= LocalAgentReadPatience.remembered {
                spent = spent.filter { now.timeIntervalSince($0.value) < rest && now.timeIntervalSince($0.value) >= 0 }
                if spent.count >= LocalAgentReadPatience.remembered {
                    spent.removeAll()
                }
            }
            spent[key] = now
        }
    }

    var count: Int {
        return lock.withLock { _ in spent.count }
    }
}
