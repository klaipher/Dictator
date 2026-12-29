import Foundation
import struct Synchronization.Mutex

public final class AIAssistantRestoreTracker {
    private let lock = Mutex(())
    private var names = Set<String>()
    private var observers: [NSObjectProtocol] = []

    public init() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AIAssistantEncryptedStorage.didUnlock, object: nil, queue: nil) { [weak self] _ in
                self?.removeAll()
            },
            center.addObserver(forName: LocalAgentPasscodeGate.didChange, object: LocalAgentPasscodeGate.shared, queue: nil) { [weak self] _ in
                if !LocalAgentPasscodeGate.shared.isLocked {
                    self?.removeAll()
                }
            },
        ]
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    public func contains(_ name: String) -> Bool {
        return lock.withLock { _ in names.contains(name) }
    }

    @discardableResult
    public func insert(_ name: String) -> Bool {
        return lock.withLock { _ in names.insert(name).inserted }
    }

    public func removeAll() {
        lock.withLock { _ in names.removeAll() }
    }
}
