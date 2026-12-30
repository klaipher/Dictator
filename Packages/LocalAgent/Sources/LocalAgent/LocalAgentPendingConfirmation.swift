public import Foundation
import struct Synchronization.Mutex

// `lock` guards the mutable state.
public final class LocalAgentPendingConfirmation: @unchecked Sendable {
    public enum Outcome: String, Equatable, Sendable {
        case approved
        case declined
        case expired
        case deferred
    }

    public enum Source: Equatable, Sendable {
        case mac
        case bot
    }

    public static let remoteKinds: Set<String> = ["send_message", "send_file"]

    public let id: String
    public let confirmation: LocalAgentConfirmation
    public let expires: Date
    private let lock = Mutex(())
    private var settled: (outcome: Outcome, source: Source)?
    private var observers: [(Outcome, Source) -> Void] = []

    public init(_ confirmation: LocalAgentConfirmation, timeout: TimeInterval, now: Date = Date(), id: String = UUID().uuidString) {
        self.id = id
        self.confirmation = confirmation
        self.expires = now.addingTimeInterval(timeout)
    }

    public var kind: String {
        return confirmation.botWebsite ? "website" : confirmation.draft?.tool ?? "confirm"
    }

    public var mayAskRemotely: Bool {
        return confirmation.lockdownCategory == nil && !confirmation.handsOff && (confirmation.botWebsite || LocalAgentPendingConfirmation.remoteKinds.contains(kind))
    }

    public var outcome: (outcome: Outcome, source: Source)? {
        return lock.withLock { _ in settled }
    }

    @discardableResult
    public func settle(_ outcome: Outcome, from source: Source, always: Bool = false) -> Bool {
        let taken = lock.withLock { _ -> (Outcome, [(Outcome, Source) -> Void])? in
            guard settled == nil else {
                return nil
            }
            let final: Outcome = confirmation.botWebsite && Date() >= expires ? .expired : outcome
            settled = (final, source)
            let notify = observers
            observers = []
            return (final, notify)
        }
        guard let taken else {
            return false
        }
        let (outcome, notify) = taken
        if always, outcome == .approved {
            confirmation.always?.choose()
        }
        notify.forEach { $0(outcome, source) }
        return true
    }

    public func observe(_ body: @escaping (Outcome, Source) -> Void) {
        let done = lock.withLock { _ -> (outcome: Outcome, source: Source)? in
            if let settled {
                return settled
            }
            observers.append(body)
            return nil
        }
        if let done {
            body(done.outcome, done.source)
        }
    }
}

public protocol LocalAgentRemoteConfirming: Sendable {
    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String) -> Result<String, LocalAgentError>
    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String, lifetime: TimeInterval, resume: Bool) -> Result<String, LocalAgentError>
    func resolveRemoteConfirm(id: String, outcome: LocalAgentPendingConfirmation.Outcome) -> Result<Bool, LocalAgentError>
    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String, always: String?, once: String?, lifetime: TimeInterval?, resume: Bool) -> Result<String, LocalAgentError>
}

public extension LocalAgentRemoteConfirming {
    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String, lifetime: TimeInterval, resume: Bool) -> Result<String, LocalAgentError> {
        return remoteConfirm(id: id, kind: kind, title: title, text: text, action: action)
    }

    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String, always: String?, once: String?, lifetime: TimeInterval?, resume: Bool) -> Result<String, LocalAgentError> {
        guard let lifetime else {
            return remoteConfirm(id: id, kind: kind, title: title, text: text, action: action)
        }
        return remoteConfirm(id: id, kind: kind, title: title, text: text, action: action, lifetime: lifetime, resume: resume)
    }
}

extension LocalAgentClient: LocalAgentRemoteConfirming {}

// `lock` guards the mutable state.
final class LocalAgentPresentedPrompt: @unchecked Sendable {
    private let lock = Mutex(())
    private var dismiss: (() -> Void)?
    private var closed = false

    func attach(_ body: @escaping () -> Void) {
        let late = lock.withLock { _ -> Bool in
            guard !closed else {
                return true
            }
            dismiss = body
            return false
        }
        if late {
            body()
        }
    }

    func close() {
        let body = lock.withLock { _ in
            closed = true
            let body = dismiss
            dismiss = nil
            return body
        }
        body?()
    }
}

public enum LocalAgentRemoteConfirmation {
    public static func start(_ pending: LocalAgentPendingConfirmation, client: @escaping @Sendable () -> any LocalAgentRemoteConfirming = { LocalAgentClient() }, queue: DispatchQueue = DispatchQueue.global(qos: .userInitiated)) {
        guard pending.mayAskRemotely else { return }
        ask(pending, client: client, queue: queue, unanswered: {})
        pending.observe { outcome, source in
            guard source == .mac else { return }
            queue.async {
                _ = client().resolveRemoteConfirm(id: pending.id, outcome: outcome)
            }
        }
    }

    public static func prompt(_ pending: LocalAgentPendingConfirmation, client: @escaping @Sendable () -> any LocalAgentRemoteConfirming = { LocalAgentClient() }, queue: DispatchQueue = DispatchQueue.global(qos: .userInitiated), main: DispatchQueue = .main, show: @escaping (@escaping (Bool, Bool) -> Void) -> () -> Void, completion: @escaping (LocalAgentPendingConfirmation.Outcome) -> Void) {
        let presented = LocalAgentPresentedPrompt()
        let finished = LocalAgentHandOff(completion)
        pending.observe { outcome, source in
            main.async {
                if source != .mac || outcome == .expired {
                    presented.close()
                }
                finished.value(outcome)
            }
        }
        let fallback = {
            guard pending.outcome == nil else { return }
            presented.attach(show { approved, always in
                pending.settle(approved ? .approved : .declined, from: .mac, always: always)
            })
        }
        guard pending.mayAskRemotely else {
            fallback()
            return
        }
        if pending.confirmation.botWebsite {
            start(pending, client: client, queue: queue)
            main.asyncAfter(deadline: .now() + max(0, pending.expires.timeIntervalSinceNow)) { [weak pending] in
                pending?.settle(.expired, from: .mac)
            }
            fallback()
            return
        }
        ask(pending, client: client, queue: queue, unanswered: {
            let late = LocalAgentHandOff(fallback)
            main.async { late.value() }
        })
    }

    public static func resume(_ pending: LocalAgentPendingConfirmation, client: @escaping @Sendable () -> any LocalAgentRemoteConfirming = { LocalAgentClient() }, queue: DispatchQueue = DispatchQueue.global(qos: .utility)) {
        guard pending.mayAskRemotely else { return }
        ask(pending, client: client, queue: queue, resume: true, unanswered: {})
        pending.observe { outcome, source in
            guard source == .mac else { return }
            queue.async {
                _ = client().resolveRemoteConfirm(id: pending.id, outcome: outcome)
            }
        }
    }

    static let longLivedThreshold: TimeInterval = 10 * 60

    private static func ask(_ pending: LocalAgentPendingConfirmation, client: @escaping @Sendable () -> any LocalAgentRemoteConfirming, queue: DispatchQueue, resume: Bool = false, now: @escaping @Sendable () -> Date = { Date() }, unanswered: @escaping () -> Void) {
        let request = LocalAgentHandOff(pending.confirmation)
        let declined = LocalAgentHandOff(unanswered)
        queue.async {
            let confirmation = request.value
            var attached = resume
            while pending.outcome == nil {
                let left = pending.expires.timeIntervalSince(now())
                let longLived = left > longLivedThreshold
                let started = now()
                let answer = client().remoteConfirm(id: pending.id, kind: pending.kind, title: confirmation.title, text: confirmation.text, action: confirmation.actionTitle, always: confirmation.always?.label, once: confirmation.oneTime?.text, lifetime: longLived ? left : nil, resume: attached)
                attached = true
                switch answer {
                case .success("approved"):
                    pending.settle(.approved, from: .bot)
                case .success("always") where confirmation.always != nil:
                    pending.settle(.approved, from: .bot, always: true)
                case .success("declined"):
                    pending.settle(.declined, from: .bot)
                case .success("expired"):
                    if pending.expires <= now().addingTimeInterval(1) || !longLived {
                        pending.settle(.expired, from: .bot)
                    }
                    return
                case .success("waiting") where longLived:
                    if now().timeIntervalSince(started) < 5 {
                        Thread.sleep(forTimeInterval: 5)
                    }
                case .success("mac"):
                    return
                default:
                    declined.value()
                    return
                }
            }
        }
    }
}
