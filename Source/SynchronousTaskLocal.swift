#if canImport(Darwin)
import Darwin
#endif

/// A task-local the runtime binds only around synchronous calls, such as matching a call's arguments.
///
/// The Swift 5.10 runtime of iOS 17, macOS 14, tvOS 17 and watchOS 10 traps on a synchronous
/// `TaskLocal.withValue` inside the body of a task group, even when nothing adds a child task while the value is
/// bound. Swift 6.0 replaced the trap with a copy, and a Debug build calls the system's own copy of `withValue`, so
/// a mock called from a task group's body crashed there. On those systems the value is bound in a thread-local
/// instead: a synchronous call can't move to another thread, so the code it runs sees the value as it would the
/// task-local. The differences there: a task started inside the call doesn't inherit the value; code that spins the
/// run loop inside the call, such as XCTest's `wait(for:)`, lets other jobs on the thread see it; and a task-local
/// binding nested inside the call, such as a default implementation's own `CuckooConfiguration.$current.withValue`,
/// doesn't win over it.
final class SynchronousTaskLocal<Value: Sendable>: Sendable {
    private let taskLocal: TaskLocal<Value>
    #if canImport(Darwin)
    /// Holds a `Box` while a binding is active on the current thread, on the systems with the trap.
    private let threadKey: pthread_key_t
    #endif

    init(_ taskLocal: TaskLocal<Value>) {
        self.taskLocal = taskLocal
        #if canImport(Darwin)
        var key = pthread_key_t()
        guard pthread_key_create(&key, nil) == 0 else {
            fatalError("Cuckoo couldn't create a thread-local key.")
        }
        threadKey = key
        #endif
    }

    /// The value bound innermost: by ``withValue(_:operation:)``, or else the task-local's.
    var value: Value {
        #if canImport(Darwin)
        if #unavailable(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2), let box = pthread_getspecific(threadKey) {
            return Unmanaged<Box<Value>>.fromOpaque(box).takeUnretainedValue().value
        }
        #endif
        return taskLocal.get()
    }

    /// Runs `operation` with `value` bound.
    func withValue<R>(_ value: Value, operation: () throws -> R) rethrows -> R {
        #if canImport(Darwin)
        if #unavailable(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2) {
            let box = Box(value)
            return try withExtendedLifetime(box) {
                let previous = pthread_getspecific(threadKey)
                pthread_setspecific(threadKey, Unmanaged.passUnretained(box).toOpaque())
                defer { pthread_setspecific(threadKey, previous) }
                return try operation()
            }
        }
        #endif
        return try taskLocal.withValue(value, operation: operation)
    }
}

#if canImport(Darwin)
/// A bound value, which the thread-local points to while its binding lasts.
private final class Box<Value: Sendable>: Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}
#endif
