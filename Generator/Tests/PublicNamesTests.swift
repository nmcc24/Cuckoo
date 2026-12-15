import Testing
@testable import CuckooGenerator

/// The names in the public declarations of generated code, which decide which of its imports must be public.
@Suite
struct PublicNamesTests {
    @Test
    func signaturesCountButBodiesDont() {
        let names = PublicNames(in: """
            public final class MockStore: Store, Cuckoo.ProtocolMock {
                public let cuckooManager = Cuckoo.MockManager.preconfiguredManager
                public func load(_ key: Key, at date: Date = Clock.now) -> [Item]? where Item: Sendable {
                    let cache = Cache()
                    return cache.items(Hidden.all)
                }
                public var count: Int { Counter.value }
                @MainActor public subscript(index: Int) -> Item { get { Fallback.item } }
            }
            """)
        #expect(names.hasPublicDeclarations)
        #expect(names.types == ["Store", "Cuckoo", "Key", "Date", "Item", "Sendable", "Int", "MainActor"])
        #expect(names.values == ["Cuckoo", "Clock"])
        #expect(names.declared == ["MockStore"])
    }

    @Test
    func onlyMembersPublicAllTheWayOutCount() {
        let names = PublicNames(in: """
            final class InternalMock {
                public func load() -> Hidden { fatalError() }
            }
            public final class PublicMock {
                func load() -> Internal { fatalError() }
                private struct Nested { public let value: Private }
                public struct Proxy<Element> { public func read() -> Element where Element: Shown { fatalError() } }
            }
            extension PublicMock {
                public func extra() -> Extended { fatalError() }
            }
            """)
        // An extension counts as public, as far as the type it extends is: its own header names that type. `Element`
        // is `Proxy`'s own.
        #expect(names.types == ["Shown", "PublicMock", "Extended"])
        #expect(names.declared == ["InternalMock", "PublicMock"])
    }

    @Test
    func inlinableBodiesCount() {
        let names = PublicNames(in: """
            public struct Helper {
                @inlinable public func run() { Inlined.run() }
                @available(iOS 17, *) public func later() { Late.run() }
            }
            """)
        #expect(names.values == ["Inlined"])
        // Attribute names count as types: a custom attribute names a declaration.
        #expect(names.types == ["inlinable", "available"])
    }

    /// A generic parameter or member type means its declaration only inside it, so another member naming the same
    /// type, `Data`, names an import's.
    @Test
    func namesDeclaredInsideADeclarationAreLocal() {
        let names = PublicNames(in: """
            public final class MockStore {
                public typealias Key = String
                public func put<Data>(_ value: Data, for key: Key) {}
                public func read() -> Data { fatalError() }
            }
            """)
        #expect(names.types == ["String", "Data"])
        #expect(names.declared == ["MockStore"])
    }

    @Test
    func conditionsOfIfConfigNameNothing() {
        let names = PublicNames(in: """
            #if canImport(UIKit)
            public final class MockScreen: Screen {}
            #endif
            """)
        #expect(names.types == ["Screen"])
        #expect(names.values.isEmpty)
    }

    @Test
    func internalCodeHasNoPublicDeclarations() {
        #expect(!PublicNames(in: "final class Mock: Store {\n    func load() -> Item { fatalError() }\n}\n").hasPublicDeclarations)
        #expect(!PublicNames(in: "").hasPublicDeclarations)
    }
}
