public import Foundation
import struct Synchronization.Mutex

public enum LocalAgentAccountLifecycle {
    public static let didRemoveAccounts = Notification.Name("LocalAgentAccountLifecycle.didRemoveAccounts")
    public static let accountsKey = "accounts"

    private static let lock = Mutex(())
    private static let gatesBox = LocalAgentGuarded<[Int64: LocalAgentPasscodeGate]>([:]) // guarded by `lock`
    private static var gates: [Int64: LocalAgentPasscodeGate] {
        _read { yield gatesBox.value }
        _modify { yield &gatesBox.value }
    }

    public static func gate(for account: Int64) -> LocalAgentPasscodeGate {
        return lock.withLock { _ in
            if let gate = gates[account] {
                return gate
            }
            let gate = LocalAgentPasscodeGate(locked: false)
            gates[account] = gate
            return gate
        }
    }

    public static func accountsRemoved(_ accounts: Set<Int64>?) {
        let revoked = lock.withLock { _ in
            let revoked: [LocalAgentPasscodeGate]
            if let accounts {
                revoked = accounts.compactMap { gates.removeValue(forKey: $0) }
            } else {
                revoked = Array(gates.values)
                gates.removeAll()
            }
            return revoked
        }
        revoked.forEach { $0.setLocked(true) }
        NotificationCenter.default.post(name: didRemoveAccounts, object: nil, userInfo: accounts.map { [accountsKey: $0] })
    }

    public static func removed(_ notification: Notification) -> Set<Int64>? {
        return notification.userInfo?[accountsKey] as? Set<Int64>
    }

    public static func includes(_ notification: Notification, account: Int64) -> Bool {
        return removed(notification).map { $0.contains(account) } ?? true
    }
}
