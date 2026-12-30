import Foundation
import Security
import struct Synchronization.Mutex

// `lock` guards the mutable state.
final class LocalAgentPeerTrust: @unchecked Sendable {
    static let shared = LocalAgentPeerTrust()
    static let maxEntries = 16
    static let lifetime: TimeInterval = 60

    struct Peer: Hashable {
        let pid: pid_t
        let pidVersion: UInt32
        let requirement: String
    }

    private let lock = Mutex(())
    private let now: () -> TimeInterval
    private let check: (Data, SecRequirement) -> Bool
    private var compiled: (text: String, requirement: SecRequirement)?
    private var passed: [Peer: TimeInterval] = [:]
    private var checks = 0

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, check: @escaping (Data, SecRequirement) -> Bool = LocalAgentPeerTrust.checkValidity) {
        self.now = now
        self.check = check
    }

    var validityChecks: Int {
        return lock.withLock { _ in checks }
    }

    func peer(of fd: Int32, satisfies requirement: String) -> Bool {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard unsafe getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else {
            return false
        }
        return satisfies(token: token, requirement: requirement)
    }

    func satisfies(token: audit_token_t, requirement: String) -> Bool {
        let peer = Peer(pid: pid_t(bitPattern: token.val.5), pidVersion: token.val.7, requirement: requirement)
        let started = now()
        let (trusted, compiledRequirement) = lock.withLock { _ -> (Bool, SecRequirement?) in
            if peer.pid > 0, let since = passed[peer], started >= since, started - since < LocalAgentPeerTrust.lifetime {
                return (true, nil)
            }
            return (false, compile(requirement))
        }
        if trusted {
            return true
        }
        guard let compiledRequirement else {
            return false
        }
        let tokenData = withUnsafeBytes(of: token) { unsafe Data($0) }
        let valid = check(tokenData, compiledRequirement)
        lock.withLock { _ in
            checks += 1
            if valid && peer.pid > 0 {
                if passed[peer] == nil && passed.count >= LocalAgentPeerTrust.maxEntries {
                    passed.removeAll()
                }
                passed[peer] = started
            } else {
                passed.removeValue(forKey: peer)
            }
        }
        return valid
    }

    private func compile(_ text: String) -> SecRequirement? {
        if let compiled, compiled.text == text {
            return compiled.requirement
        }
        var requirement: SecRequirement?
        guard unsafe SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            return nil
        }
        compiled = (text, requirement)
        return requirement
    }

    static func checkValidity(_ token: Data, _ requirement: SecRequirement) -> Bool {
        var code: SecCode?
        guard unsafe SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: token] as CFDictionary, [], &code) == errSecSuccess, let code else {
            return false
        }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
