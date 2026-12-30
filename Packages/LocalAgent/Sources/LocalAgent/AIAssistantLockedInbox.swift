import Foundation
import struct Synchronization.Mutex

// `lock` guards the mutable state.
public final class AIAssistantLockedInbox: @unchecked Sendable {
    public enum Outcome {
        case delivered
        case queued
        case full
    }

    public static let shared = AIAssistantLockedInbox()
    public static let defaultCountLimit = 200
    public static let defaultByteLimit = 64 * 1024 * 1024

    private let lock = Mutex(())
    private var held: [(delivery: () -> Void, bytes: Int, account: Int64?)] = []
    private var heldBytes = 0
    private var observer: any NSObjectProtocol?
    private var removalObserver: any NSObjectProtocol?
    private var draining = false
    private let countLimit: Int
    private let byteLimit: Int

    public init(countLimit: Int = AIAssistantLockedInbox.defaultCountLimit, byteLimit: Int = AIAssistantLockedInbox.defaultByteLimit) {
        self.countLimit = countLimit
        self.byteLimit = byteLimit
    }

    public var count: Int {
        return lock.withLock { _ in held.count }
    }

    public var bytes: Int {
        return lock.withLock { _ in heldBytes }
    }

    public func whenUnlocked(bytes: Int = 0, account: Int64? = nil, _ delivery: @escaping () -> Void) -> Outcome {
        if !AIAssistantEncryptedStorage.isLocked, lock.withLock({ _ in held.isEmpty }) {
            delivery()
            return .delivered
        }
        guard admit(bytes: bytes) else {
            return .full
        }
        append({ [weak self] in self?.redeliver(bytes: bytes, account: account, delivery) }, bytes: bytes, account: account)
        return .queued
    }

    public func hold(account: Int64? = nil, _ delivery: @escaping () -> Void) {
        append(delivery, bytes: 0, account: account)
    }

    public func drop(accounts: Set<Int64>?) {
        lock.withLock { _ in
            let kept = held.filter { item in
                guard let accounts else { return false }
                return item.account.map { !accounts.contains($0) } ?? true
            }
            held = kept
            heldBytes = kept.reduce(0) { $0 + $1.bytes }
        }
    }

    private func redeliver(bytes: Int, account: Int64?, _ delivery: @escaping () -> Void) {
        guard AIAssistantEncryptedStorage.isLocked else {
            delivery()
            return
        }
        append({ [weak self] in self?.redeliver(bytes: bytes, account: account, delivery) }, bytes: bytes, account: account)
    }

    private func admit(bytes: Int) -> Bool {
        return lock.withLock { _ in held.count < countLimit && heldBytes + bytes <= byteLimit }
    }

    private func append(_ delivery: @escaping () -> Void, bytes: Int, account: Int64?) {
        lock.withLock { _ in
            held.append((delivery, bytes, account))
            heldBytes += bytes
            if observer == nil {
                observer = NotificationCenter.default.addObserver(forName: AIAssistantEncryptedStorage.didUnlock, object: nil, queue: nil) { [weak self] _ in
                    self?.scheduleDrain()
                }
                removalObserver = NotificationCenter.default.addObserver(forName: LocalAgentAccountLifecycle.didRemoveAccounts, object: nil, queue: nil) { [weak self] notification in
                    self?.drop(accounts: LocalAgentAccountLifecycle.removed(notification))
                }
            }
        }
        if !AIAssistantEncryptedStorage.isLocked {
            scheduleDrain()
        }
    }

    private func scheduleDrain() {
        let start = lock.withLock { _ in
            let start = !draining && !held.isEmpty
            draining = draining || start
            return start
        }
        guard start else { return }
        DispatchQueue.main.async { [weak self] in
            self?.drainNext()
        }
    }

    private func drainNext() {
        let taken = lock.withLock { _ -> (next: (delivery: () -> Void, bytes: Int, account: Int64?), more: Bool)? in
            guard !held.isEmpty, !AIAssistantEncryptedStorage.isLocked else {
                draining = false
                return nil
            }
            let next = held.removeFirst()
            heldBytes -= next.bytes
            let more = !held.isEmpty
            if !more {
                draining = false
            }
            return (next, more)
        }
        guard let taken else {
            return
        }
        let (next, more) = taken
        next.delivery()
        if more {
            DispatchQueue.main.async { [weak self] in
                self?.drainNext()
            }
        }
    }
}
