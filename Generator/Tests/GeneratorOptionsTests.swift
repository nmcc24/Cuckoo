import Foundation
import Testing
@testable import CuckooGenerator

/// What the Cuckoofile options do to the generated mocks. The fixture matrix and the runtime tests compile the
/// results; these pin the generated text.
@Suite
struct GeneratorOptionsTests {
    @Test
    func protocolsOnlySkipsClasses() async throws {
        let source = "protocol Service {}\nclass Store {}"
        let output = try await generate(source: source, options: "protocolsOnly = true")
        #expect(output.contains("class MockService"))
        #expect(!output.contains("MockStore"))
        #expect(try await generate(source: source).contains("class MockStore"))
    }

    @Test
    func mocksRepeatInheritedMembers() async throws {
        let source = """
            protocol Base {
                func base()
            }
            protocol Derived: Base {
                func derived()
            }
            """
        // Each mock spells a member in its mock, stubbing proxy, verification proxy and stub: MockDerived repeats
        // Base's members, so `base()` is written twice as often as `derived()`.
        let output = try await generate(source: source)
        #expect(occurrences(of: "func base()", in: output) == 2 * occurrences(of: "func derived()", in: output))
    }

    /// A removed option gets the unknown-key warning, so a Cuckoofile that still sets one says so.
    @Test(arguments: ["enableInheritance = false", "glob = false", "omitHeaders = true"])
    func removedOptionsAreUnknownKeys(option: String) {
        let warnings = Cuckoofile.warnings(for: """
            [modules.App]
            sources = ["App.swift"]

            [modules.App.options]
            \(option)
            """)
        let key = String(option.prefix { $0 != " " })
        #expect(warnings.contains { $0.hasPrefix("The Cuckoofile key 'modules.App.options.\(key)' isn't one Cuckoo reads") })
    }

    @Test
    func regexKeepsTypesMatchingAnyPattern() async throws {
        let output = try await generate(
            source: """
                protocol UserService {}
                protocol UserRepository {}
                protocol Clock {}
                """,
            moduleKeys: #"regex = ["Service$", "^UserRepo"]"#
        )
        #expect(output.contains("class MockUserService"))
        #expect(output.contains("class MockUserRepository"))
        #expect(!output.contains("MockClock"))
    }

    @Test
    func singleRegexStillWorks() async throws {
        let output = try await generate(source: "protocol UserService {}\nprotocol Clock {}", moduleKeys: #"regex = "Service$""#)
        #expect(output.contains("class MockUserService"))
        #expect(!output.contains("MockClock"))
    }

    private let storesSource = """
        protocol Store {}
        enum Settings {
            protocol Store {}
        }
        protocol Clock {}
        """

    /// `exclude` names a type as its module qualifies it, exactly: `Store` is the top-level one only.
    @Test
    func excludeMatchesTheQualifiedName() async throws {
        let nested = try await generate(source: storesSource, moduleKeys: #"exclude = ["Settings.Store"]"#)
        #expect(occurrences(of: "class MockStore", in: nested) == 1)
        #expect(!nested.contains("extension Settings"))
        let topLevel = try await generate(source: storesSource, moduleKeys: #"exclude = ["Store"]"#)
        #expect(occurrences(of: "class MockStore", in: topLevel) == 1)
        #expect(topLevel.contains("extension Settings"))
    }

    /// A pattern matches a type's qualified name.
    @Test
    func regexMatchesTheQualifiedName() async throws {
        let output = try await generate(source: storesSource, moduleKeys: #"regex = "^Settings\\.""#)
        #expect(occurrences(of: "class MockStore", in: output) == 1)
        #expect(output.contains("extension Settings"))
        #expect(!output.contains("MockClock"))
    }

    /// An `exclude` entry or a pattern that names no class or protocol is a warning, as a module prefix is outside
    /// an entry spanning several modules.
    @Test
    func unmatchedExcludesAndPatternsWarn() async throws {
        let output = try await capturingOutput {
            _ = try await generate(source: storesSource, moduleKeys: """
                exclude = ["App.Settings.Store", "Clock"]
                regex = ["Store", "^Timer"]
                """)
        }
        #expect(output.contains("warning: cuckoo: The entry 'App' excludes 'App.Settings.Store', which names no type of its sources."))
        #expect(!output.contains("excludes 'Clock'"))
        #expect(output.contains("warning: cuckoo: The entry 'App' has the regex '^Timer', which matches no type of its sources."))
        #expect(!output.contains("regex 'Store'"))
    }

    /// A type Cuckoo doesn't mock, private, `final` or a protocol it can't mock, is still one the sources declare:
    /// excluding it isn't a mistake.
    @Test
    func excludingAnUnmockedTypeDoesntWarn() async throws {
        let output = try await capturingOutput {
            _ = try await generate(source: """
                private protocol Hidden {}
                final class Sealed {}
                protocol Tree { associatedtype Node: Tree where Node.Node == Self }
                protocol Leaf: Tree {}
                protocol Clock {}
                """, moduleKeys: #"exclude = ["Hidden", "Sealed", "Tree", "Leaf"]"#)
        }
        #expect(!output.contains("excludes"))
    }

    /// In an entry whose `sources` table spans several modules, an `exclude` entry may start with the module.
    @Test
    func excludeTakesAModulePrefixInAnEntrySpanningModules() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "CuckooExclude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try "protocol Store {}\nprotocol Clock {}".write(to: directory.appending(path: "App.swift"), atomically: true, encoding: .utf8)
        try "protocol Ledger {}".write(to: directory.appending(path: "Core.swift"), atomically: true, encoding: .utf8)
        let modules = try Cuckoofile.modules(
            from: """
                [modules.Both]
                sources = { App = ["App.swift"], Core = ["Core.swift"] }
                output = "Mocks.swift"
                exclude = ["Core.Ledger", "App.Clock"]
                """,
            configurationPath: Path(directory.appending(path: "Cuckoofile.toml").path(percentEncoded: false)),
            overriddenOutput: nil,
            requestedModuleName: nil
        )
        var output = ""
        let warnings = try await capturingOutput {
            output = try await Generator.generate(for: try #require(modules.first), singleFileOutput: true, verbose: false)
                .map(\.contents)
                .joined(separator: "\n")
        }
        #expect(output.contains("class MockStore"))
        #expect(!output.contains("MockLedger"))
        #expect(!output.contains("MockClock"))
        #expect(!warnings.contains("excludes"))
    }

    @Test
    func mockPrefixAndSuffixNameEveryReference() async throws {
        let output = try await generate(
            source: """
                protocol Service {
                    var name: String { get }
                    func run(_ value: Int) -> Int
                    static func make() -> Self
                }
                actor Worker {}
                protocol Store: Actor {
                    func load() -> Int
                }
                """,
            options: """
                mockPrefix = "Fake"
                mockSuffix = "Double"
                """
        )
        #expect(output.contains("final class FakeServiceDouble: Service,"))
        #expect(output.contains("actor FakeStoreDouble: Store,"))
        #expect(output.contains("typealias __CuckooSelf = FakeServiceDouble"))
        #expect(output.contains("cuckooManager.createStub(for: FakeServiceDouble.self,"))
        #expect(output.contains("final class ServiceStub: Service"))
        #expect(!output.contains("MockService"))
        #expect(!output.contains("MockStore"))
    }

    /// Brightify/Cuckoo#561: the mocked module is imported with every `@_spi` group its mocked declarations use,
    /// because a testable import doesn't make SPI visible, and a public mock repeats `@_spi` wherever it's public.
    @Test
    func spiGroupsReachTheImportsAndThePublicMocks() async throws {
        let output = try await generate(
            source: """
                @_spi(Tools) import Foundation
                import Dispatch

                @_spi(Internal) public struct Token {}

                public protocol Service {
                    func open()
                    @_spi(Internal) func secret(_ token: Token)
                }

                @_spi(Admin) public protocol AdminService {
                    func reset()
                }

                internal protocol Plain {
                    func run()
                }
                """,
            moduleKeys: #"testableImports = ["App"]"#
        )
        let imports = output.lines.filter { $0.hasSuffix("import Foundation") || $0.hasSuffix("import App") || $0.hasSuffix("import Dispatch") || $0.hasSuffix("import Cuckoo") }
        #expect(imports == [
            "public import Cuckoo",
            "@_spi(Tools) import Foundation",
            "import Dispatch",
            "@_spi(Internal) @_spi(Admin) @testable public import App",
        ])
        // The mock and the nop stub declare the member public. (Fixture 28 compiles the default implementation
        // caller's copy.)
        #expect(occurrences(of: "@_spi(Internal)\n    public func secret(_ p0: Token)", in: output) == 2)
        // The proxies' members are internal, and can't be SPI.
        #expect(!output.contains("@_spi(Internal)\n    func secret"))
        #expect(output.contains("@_spi(Admin)\npublic nonisolated final class MockAdminService"))
        #expect(output.contains("@_spi(Admin)\npublic nonisolated final class AdminServiceStub"))
        #expect(!output.contains("@_spi(Admin)\n    public func reset"))
    }

    /// `defaultIsolation = "MainActor"` gives the types that state no isolation the module's default, as the
    /// compiler does, so a generic protocol's default-implementation wrapper is isolated like the protocol.
    @Test
    func defaultIsolationIsolatesUnannotatedTypes() async throws {
        let source = """
            protocol Store {
                associatedtype Key: Hashable
                func value(for key: Key) -> Int
                func load<T>(_ hint: T) async -> Key
            }
            nonisolated protocol Clock {
                func now() -> Int
            }
            """
        let isolated = try await generate(source: source, options: #"defaultIsolation = "MainActor""#)
        #expect(isolated.contains("@MainActor final class __DefaultImplCaller: Store {"))
        #expect(isolated.contains("@MainActor func enableDefaultImplementation<"))
        #expect(isolated.contains("final class MockStore<Key: Hashable>: Store,"))
        #expect(!isolated.contains("nonisolated final class MockStore"))
        // A protocol that opts out stays nonisolated.
        #expect(isolated.contains("nonisolated final class MockClock"))

        let plain = try await generate(source: source, options: #"defaultIsolation = "nonisolated""#)
        #expect(plain == (try await generate(source: source)))
        #expect(plain.contains("nonisolated final class __DefaultImplCaller: Store, Sendable {"))
    }

    @Test
    func defaultIsolationIsValidated() async throws {
        let error = await #expect(throws: (any Error).self) {
            try await generate(source: "protocol Store {}", options: #"defaultIsolation = "@MainActor""#)
        }
        #expect(String(describing: try #require(error)).contains(#"use "MainActor" or "nonisolated""#))
    }

    private func occurrences(of text: String, in output: String) -> Int {
        output.ranges(of: text).count
    }

    private func generate(source: String, moduleKeys: String = "", options: String = "") async throws -> String {
        try await generateMocks(source: source, moduleKeys: moduleKeys, options: options)
    }
}
