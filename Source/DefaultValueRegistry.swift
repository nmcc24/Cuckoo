/// Default values for unstubbed calls, shared by every test. Prefer `CuckooConfiguration.defaultValues` (or the
/// `.cuckoo(defaultValues:)` trait) for values that only some tests need: those don't leak into tests running in
/// parallel.
///
/// Cuckoo has no default values of its own besides `Void`'s: any value it picked, such as `0` or `nil`, could be one
/// the real code returns, and a test could pass on it by accident. Register the values a test may rely on.
public enum DefaultValueRegistry {
    private static let defaultRegisteredTypes: [ObjectIdentifier: DefaultValueFactory] = [
        ObjectIdentifier(Void.self): DefaultValueFactory(Void())
    ]
    
    private static let registeredTypes = Locked(defaultRegisteredTypes)
    
    /// Registers `value` as the default for `type`, replacing any earlier one, for every test.
    public static func register<T: Sendable>(_ value: T, for type: T.Type = T.self) {
        replace(type, with: DefaultValueFactory(value))
    }

    /// Registers `factory` to make the default for `type`, replacing any earlier one, for every test. Each unstubbed
    /// call gets a new value, so `type` needn't be `Sendable`: a class, or a tuple that holds one.
    public static func register<T>(for type: T.Type = T.self, factory: @escaping @Sendable () -> T) {
        replace(type, with: DefaultValueFactory(factory))
    }

    
    /// The default the current configuration or the registry holds for `type`. Crashes when there is none, with a
    /// message naming the type.
    public static func defaultValue<T>(for type: T.Type) -> T {
        if let value = unstubbedValue(for: type) {
            return value
        }
        fatalError("Type \(T.self) does not have default return value registered.")
    }
    
    /// Registers `factory` for `type`, releasing the one it replaces after the lock is, since that value's `deinit`
    /// may query the registry.
    private static func replace<T>(_ type: T.Type, with factory: DefaultValueFactory) {
        let replaced = registeredTypes.withLock { $0.updateValue(factory, forKey: ObjectIdentifier(type)) }
        withExtendedLifetime(replaced) {}
    }

    /// Removes every registered default except `Void`'s.
    public static func reset() {
        // The removed values are released after the lock is, since a value's `deinit` may query the registry.
        // `withExtendedLifetime` keeps them alive that long; a discarded result could be released inside the lock.
        let removed = registeredTypes.withLock { types in
            defer { types = defaultRegisteredTypes }
            return types
        }
        withExtendedLifetime(removed) {}
    }
    
    /// The default value for an unstubbed call returning `T`: the one the current configuration or the registry
    /// holds, or `nil` if there is none.
    static func unstubbedValue<T>(for type: T.Type) -> T? {
        if let value = CuckooConfiguration.scoped.value.defaultValues.value(for: type) {
            return value
        }
        return registeredTypes.withLock({ $0[ObjectIdentifier(type)] })?.make(type)
    }
}

/// Makes a registered default value. A `Sendable` value is shared; a factory makes a new value each time.
struct DefaultValueFactory: Sendable {
    private let make: @Sendable () -> Any

    init<T: Sendable>(_ value: T) {
        // Boxed explicitly, so a registered `nil` is returned as a value rather than as no value.
        let boxed: any Sendable = value
        make = { boxed }
    }

    init<T>(_ factory: @escaping @Sendable () -> T) {
        make = { factory() as Any }
    }

    /// A new value, or `nil` if it isn't a `T`.
    func make<T>(_: T.Type) -> T? {
        make() as? T
    }
}
