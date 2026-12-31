import Dispatch
import Foundation
import SwiftSignalKit
import struct Synchronization.Mutex

// A process-wide value that the app or a test replaces while tasks on any thread read it.
final class LocalAgentSetting<Value: Sendable>: Sendable {
    private let state: Mutex<Value>

    init(_ value: Value) {
        self.state = Mutex(value)
    }

    var value: Value {
        get {
            return state.withLock { $0 }
        }
        set {
            state.withLock { $0 = newValue }
        }
    }
}

// Storage for statics that one named lock guards; the compiler cannot see the guard.
final class LocalAgentGuarded<Value>: @unchecked Sendable {
    var value: Value

    init(_ value: Value) {
        self.value = value
    }
}

// A value that one thread hands to another and does not use again: a completion, a parsed payload, a callback.
struct LocalAgentHandOff<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}

final class LocalAgentCallbackResult<Value: Sendable>: Sendable {
    private enum State: Sendable {
        case pending
        case ready(Value)
        case closed
    }

    private let state = Mutex<State>(.pending)
    private let completion = DispatchSemaphore(value: 0)

    var isReady: Bool {
        return state.withLock {
            if case .ready = $0 {
                return true
            }
            return false
        }
    }

    func complete(_ value: Value) {
        let changed = state.withLock { state in
            guard case .pending = state else {
                return false
            }
            state = .ready(value)
            return true
        }
        if changed {
            completion.signal()
        }
    }

    func wait(using wait: (DispatchSemaphore) -> Bool) -> Value? {
        let accepted = wait(completion)
        let value = take()
        return accepted ? value : nil
    }

    func take() -> Value? {
        let previous = state.withLock { state in
            let previous = state
            state = .closed
            return previous
        }
        guard case let .ready(value) = previous else {
            return nil
        }
        return value
    }
}

// Gives a signal that never sends a value the value type that `then` appends.
func retypedNever<T, E>() -> (Signal<Never, E>) -> Signal<T, E> {
    return { signal in
        Signal { subscriber in
            signal.start(error: { subscriber.putError($0) }, completed: { subscriber.putCompletion() })
        }
    }
}
