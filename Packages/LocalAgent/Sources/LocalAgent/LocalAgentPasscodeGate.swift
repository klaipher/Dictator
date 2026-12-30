public import Foundation
import struct Synchronization.Mutex

// `lock` guards `locked` and `generation`.
public final class LocalAgentPasscodeGate: @unchecked Sendable {
    public static let shared = LocalAgentPasscodeGate()
    public static let didChange = Notification.Name("LocalAgentPasscodeGate.didChange")

    struct Lease: Sendable {
        fileprivate let gate: LocalAgentPasscodeGate
        fileprivate let generation: UInt64

        var isValid: Bool {
            return gate.accepts(generation)
        }
    }

    private let lock = Mutex(())
    private var locked: Bool
    private var generation: UInt64 = 0

    public init(locked: Bool = true) {
        self.locked = locked
    }

    public var isLocked: Bool {
        return lock.withLock { _ in locked }
    }

    public func setLocked(_ locked: Bool) {
        let changed = lock.withLock { _ in
            let changed = self.locked != locked
            if changed {
                self.locked = locked
                generation &+= 1
            }
            return changed
        }
        if changed {
            NotificationCenter.default.post(name: LocalAgentPasscodeGate.didChange, object: self)
        }
    }

    public func authorizationCheck() -> () -> Bool {
        let operation = LocalAgentOperationAccess.current
        let lease = acquire()
        return { lease?.isValid == true && operation?.isValid != false }
    }

    func acquire() -> Lease? {
        return lock.withLock { _ in
            guard !locked else {
                return nil
            }
            return Lease(gate: self, generation: generation)
        }
    }

    func invalidateOperations() {
        lock.withLock { _ in generation &+= 1 }
    }

    private func accepts(_ generation: UInt64) -> Bool {
        return lock.withLock { _ in !locked && self.generation == generation }
    }
}

final class LocalAgentOperationAccess: NSObject, Sendable {
    private static let threadKey = "LocalAgentOperationAccess.current"
    private let leases: [LocalAgentPasscodeGate.Lease?]
    private let parent: LocalAgentOperationAccess?

    init(gates: [LocalAgentPasscodeGate]) {
        self.leases = gates.map { $0.acquire() }
        self.parent = LocalAgentOperationAccess.current
    }

    var isValid: Bool {
        return parent?.isValid != false && leases.allSatisfy { $0?.isValid == true }
    }

    static var current: LocalAgentOperationAccess? {
        return Thread.current.threadDictionary[threadKey] as? LocalAgentOperationAccess
    }

    static var isAllowed: Bool {
        return current?.isValid ?? !LocalAgentPasscodeGate.shared.isLocked
    }

    func perform<T>(_ body: () -> T) -> T {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[LocalAgentOperationAccess.threadKey]
        dictionary[LocalAgentOperationAccess.threadKey] = self
        defer { dictionary[LocalAgentOperationAccess.threadKey] = previous }
        return body()
    }
}
