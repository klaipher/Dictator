import Foundation

/// A stored value that more than one queue reads and writes: every access takes the value's own lock. A class's own lock
/// still groups the steps that belong together; this one is only ever taken last, so the two cannot deadlock.
@propertyWrapper
public final class LockGuarded<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    public init(wrappedValue: Value) {
        stored = wrappedValue
    }

    public var wrappedValue: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            let previous = stored
            stored = newValue
            lock.unlock()
            // The old value goes away outside the lock: its deinit may read this property.
            withExtendedLifetime(previous) {}
        }
        // A change in place (`list.append`) is one step.
        _modify {
            lock.lock()
            defer { lock.unlock() }
            yield &stored
        }
    }
}

/// A `lazy var` that more than one queue may touch first: the value is made once, under its own lock.
final class LockGuardedLazy<Value>: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var stored: Value?

    func get(_ make: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        if let stored {
            return stored
        }
        let value = make()
        stored = value
        return value
    }

    func set(_ value: Value) {
        lock.lock()
        let previous = stored
        stored = value
        lock.unlock()
        withExtendedLifetime(previous) {}
    }
}
