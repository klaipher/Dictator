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

// Gives a signal that never sends a value the value type that `then` appends.
func retypedNever<T, E>() -> (Signal<Never, E>) -> Signal<T, E> {
    return { signal in
        Signal { subscriber in
            signal.start(error: { subscriber.putError($0) }, completed: { subscriber.putCompletion() })
        }
    }
}
