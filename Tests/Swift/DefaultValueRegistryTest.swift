@testable import Cuckoo
import Testing

/// The registry is global, so these tests register defaults only for types of their own, which no other test uses,
/// and run one at a time because `reset()` clears what the others register.
@Suite(.serialized)
struct DefaultValueRegistryTest {
    private struct Marker: Sendable, Hashable {
        let value: Int
    }

    init() {
        DefaultValueRegistry.reset()
    }

    @Test
    func reset() {
        DefaultValueRegistry.register([Marker(value: 1)], for: [Marker].self)
        DefaultValueRegistry.reset()
        #expect(DefaultValueRegistry.unstubbedValue(for: [Marker].self) == nil)
    }

    /// Cuckoo picks no values a real implementation could return: only `Void`, which has one, has a default.
    @Test
    func onlyVoidHasABuiltInDefault() {
        DefaultValueRegistry.reset()
        #expect(DefaultValueRegistry.unstubbedValue(for: Void.self) != nil)
        #expect(DefaultValueRegistry.unstubbedValue(for: Int.self) == nil)
        #expect(DefaultValueRegistry.unstubbedValue(for: String.self) == nil)
        #expect(DefaultValueRegistry.unstubbedValue(for: Bool.self) == nil)
        #expect(DefaultValueRegistry.unstubbedValue(for: Marker?.self) == nil)
        #expect(DefaultValueRegistry.unstubbedValue(for: [Marker].self) == nil)
        #expect(DefaultValueRegistry.unstubbedValue(for: (Marker, Marker).self) == nil)
    }

    /// A replaced or reset value is released outside the registry's lock, so a `deinit` that queries the registry
    /// doesn't deadlock.
    @Test
    func replacedAndResetValuesAreReleasedOutsideTheLock() {
        final class QueriesRegistryOnDeinit: Sendable {
            let released: Locked<Bool>
            init(released: Locked<Bool>) {
                self.released = released
            }
            deinit {
                _ = DefaultValueRegistry.unstubbedValue(for: Int.self)
                released.withLock { $0 = true }
            }
        }
        let replaced = Locked(false)
        let removed = Locked(false)
        DefaultValueRegistry.register(QueriesRegistryOnDeinit(released: replaced))

        DefaultValueRegistry.register(QueriesRegistryOnDeinit(released: removed))
        #expect(replaced.withLock { $0 })

        DefaultValueRegistry.reset()
        #expect(removed.withLock { $0 })
    }

    @Test
    func aFactoryMakesANewValueForEachCall() {
        final class Box {}
        DefaultValueRegistry.register(for: Box.self) { Box() }
        let first = DefaultValueRegistry.defaultValue(for: Box.self)
        let second = DefaultValueRegistry.defaultValue(for: Box.self)
        #expect(first !== second)
        DefaultValueRegistry.reset()
    }

    @Test
    func registerValue() {
        let value = Marker(value: 10)
        DefaultValueRegistry.register(value, for: Marker.self)
        #expect(DefaultValueRegistry.defaultValue(for: Marker.self) == value)
    }

    @Test
    func registerSet() {
        let value: Set = [Marker(value: 1)]
        DefaultValueRegistry.register(value, for: Set<Marker>.self)
        #expect(DefaultValueRegistry.defaultValue(for: Set<Marker>.self) == value)
    }

    @Test
    func registerArray() {
        let value = [Marker(value: 1)]
        DefaultValueRegistry.register(value, for: Array<Marker>.self)
        #expect(DefaultValueRegistry.defaultValue(for: Array<Marker>.self) == value)
    }

    @Test
    func registerDictionary() {
        let value = ["A": Marker(value: 1)]
        DefaultValueRegistry.register(value, for: Dictionary<String, Marker>.self)
        #expect(DefaultValueRegistry.defaultValue(for: Dictionary<String, Marker>.self) == value)
    }

    @Test
    func registerOptional() {
        let value = Marker(value: 1) as Marker?
        DefaultValueRegistry.register(value, for: Optional<Marker>.self)
        #expect(DefaultValueRegistry.defaultValue(for: Optional<Marker>.self) == value)
    }

    /// A tuple is registered as a whole, as any other type.
    @Test
    func registerTuples() {
        let pair = (Marker(value: 1), Marker(value: 2))
        DefaultValueRegistry.register(pair, for: (Marker, Marker).self)
        #expect(DefaultValueRegistry.defaultValue(for: (Marker, Marker).self) == pair)

        let six = (Marker(value: 1), Marker(value: 2), Marker(value: 3), Marker(value: 4), Marker(value: 5),
                   Marker(value: 6))
        DefaultValueRegistry.register(six, for: (Marker, Marker, Marker, Marker, Marker, Marker).self)
        #expect(DefaultValueRegistry.defaultValue(for: (Marker, Marker, Marker, Marker, Marker, Marker).self) == six)
    }
}
