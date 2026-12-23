import Foundation
import Testing
@testable import CuckooGenerator

/// Where the Swift module of the sources is known, the generated file imports each type they declare by name, so
/// the name means that type even where another import of the joined file declares the same name. The fixture
/// matrix and the runtime tests compile the results; these pin the generated text.
@Suite
struct ScopedImportsTests {
    private let files = [
        "App/Screen.swift": """
            import Foundation

            struct Namespace {}
            protocol Screen {
                func show(_ namespace: Namespace)
            }
            private struct Hidden {}
            fileprivate enum AlsoHidden {}
            """,
        "Core/Store.swift": """
            public protocol Store {
                func load() -> Int
            }
            actor Cache {}
            public typealias Key = String
            #if os(macOS)
            enum Platform {}
            #elseif DEBUG
            enum DebugPlatform {}
            #endif
            """,
    ]

    @Test
    func sourcesTableImportsEachTypeFromItsModule() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { App = ["App/*.swift"], Core = ["Core/*.swift"] }
                testableImports = ["App", "Core"]
                """
        )
        let joined = output.joined(separator: "\n\n")
        #expect(scopedImports(in: joined) == [
            "@testable import struct App.Namespace",
            "@testable import protocol App.Screen",
            "@testable import protocol Core.Store",
            "@testable import class Core.Cache",
            "@testable import typealias Core.Key",
            "#if (os(macOS))",
            "@testable import enum Core.Platform",
            "#if !(os(macOS)) && (DEBUG)",
            "@testable import enum Core.DebugPlatform",
        ])
        // A single file needs them once, however many sources it joins.
        #expect(output.count == 2)
        #expect(scopedImports(in: output[1]).isEmpty)
    }

    /// Each file of a directory output imports what its source sees: its own module, not the entry's other ones,
    /// so a type both declare means its own module's.
    @Test
    func everyFileOfADirectoryOutputImportsItsOwnModule() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { App = ["App/*.swift"], Core = ["Core/*.swift"] }
                testableImports = ["Cuckoo", "App", "Core"]
                """,
            singleFileOutput: false
        )
        #expect(output.count == 2)
        let app = try #require(output.first { $0.contains("'App/Screen.swift'") })
        let core = try #require(output.first { $0.contains("'Core/Store.swift'") })
        #expect(app.contains("@testable import Cuckoo\n@testable import App\n"))
        #expect(app.contains(" import struct App.Namespace\n"))
        #expect(!app.contains("Core"))
        #expect(core.contains("@testable import Core\n"))
        #expect(core.contains(" import protocol Core.Store\n"))
        #expect(!core.contains("App"))
    }

    /// The build plugin's split output: each module's mocks import that module and what its sources import, but
    /// not the entry's other modules, so a type that another of them declares too, even in a file the entry doesn't
    /// list, isn't ambiguous. The rest, here a file of no module the entry knows, keep every import.
    @Test
    func splitOutputImportsEachModuleOnlyInItsFile() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { App = ["App/*.swift"], Core = ["Core/*.swift"], Feature = ["Feature/*.swift"] }
                testableImports = ["Cuckoo", "App", "Core", "Feature", "Elsewhere"]
                imports = ["Foundation"]
                """,
            extraFiles: [
                // Refers to `Core.Store` and to App's `Namespace`: it imports both.
                "Feature/Flow.swift": """
                    import App
                    import Core
                    protocol Flow {
                        func run(_ store: any Store, in namespace: Namespace)
                    }
                    """,
            ],
            splitModules: ["App", "Core", "Feature", "Empty"]
        )
        let app = try #require(output["App"])
        // A testable import that isn't one of the entry's modules stays, as in one file.
        #expect(app.hasPrefix("import Foundation\n@testable import Cuckoo\n@testable import App\n@testable import Elsewhere\n@testable import struct App.Namespace\n"))
        #expect(!app.contains("Core") && !app.contains("Feature"))
        #expect(app.contains("class MockScreen"))
        let core = try #require(output["Core"])
        #expect(!core.contains("App") && !core.contains("Feature"))
        #expect(core.contains("class MockStore"))
        let feature = try #require(output["Feature"])
        #expect(feature.contains("@testable import App\n@testable import Core\n@testable import Feature\n@testable import Elsewhere\n"))
        #expect(feature.contains("class MockFlow"))
        #expect(output["Empty"] == "")
        #expect(output[""] == "")
    }

    /// A mock has the members of the parents it inherits from, written with what the parents' files import: their
    /// imports and modules come along. A name the file's own module declares is imported by name from that module
    /// only, as its declaration hides another module's in the source.
    @Test
    func splitOutputKeepsWhatInheritedMembersNeed() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Kit = ["Kit/*.swift"], Child = ["Child/*.swift"], App = ["App/*.swift"] }
                testableImports = ["Cuckoo", "Kit", "Child", "App", "Models"]
                """,
            extraFiles: [
                "Kit/Base.swift": """
                    import Models
                    public protocol Base {
                        func pay() -> Money
                    }
                    """,
                "Child/Child.swift": """
                    import App
                    import Kit
                    struct Namespace {}
                    public protocol Child: Base {
                        func count() -> Int
                    }
                    """,
            ],
            splitModules: ["Kit", "Child", "App"]
        )
        let child = try #require(output["Child"])
        #expect(child.contains("@testable import Models\n"))
        #expect(child.contains("@testable import Kit\n"))
        #expect(child.contains("@testable import App\n"))
        #expect(child.contains("@testable import Child\n"))
        #expect(child.contains("import struct Child.Namespace\n"))
        #expect(!child.contains("App.Namespace"))
        #expect(child.contains("class MockChild"))
    }

    /// Without a testable import, only the public types are visible.
    @Test
    func plainImportsGetOnlyThePublicTypes() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { App = ["App/*.swift"], Core = ["Core/*.swift"] }
                imports = ["Core"]
                testableImports = ["App"]
                """
        )
        let lines = scopedImports(in: output.joined(separator: "\n\n"))
        #expect(lines.contains("import protocol Core.Store"))
        #expect(lines.contains("import typealias Core.Key"))
        #expect(!lines.contains { $0.contains("Core.Cache") || $0.contains("Core.Platform") })
    }

    /// A module the generated file doesn't import gets no scoped imports either.
    @Test
    func unimportedModulesAreLeftOut() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { App = ["App/*.swift"], Core = ["Core/*.swift"] }
                testableImports = ["App"]
                """
        )
        #expect(!output.joined().contains("Core."))
    }

    /// The build plugin names the module it generates for and its directory, through `CUCKOO_SOURCE_MODULE` and
    /// `CUCKOO_SOURCE_MODULE_DIRECTORY`. A listed file outside that directory belongs to another module, which
    /// the plugin can't name, so its types get no scoped imports.
    @Test
    func pluginSourceModuleCoversItsDirectory() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = ["App/*.swift", "Core/*.swift"]
                testableImports = ["App"]
                imports = ["Core"]
                """,
            sourceModuleName: "App"
        )
        #expect(scopedImports(in: output.joined()) == [
            "@testable import struct App.Namespace",
            "@testable import protocol App.Screen",
        ])
    }

    /// Without a module, an array of sources generates what it always did.
    @Test
    func arrayWithoutModuleIsUnchanged() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = ["App/*.swift", "Core/*.swift"]
                testableImports = ["App", "Core"]
                """
        )
        #expect(scopedImports(in: output.joined()).isEmpty)
    }

    /// A joined file has every source's imports once, at its top, and each module once, in its strongest form.
    @Test
    func joinedFileImportsEachModuleOnceAtTheTop() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { App = ["App/*.swift"], Core = ["Core/*.swift"] }
                imports = ["Foundation"]
                testableImports = ["Cuckoo", "App", "Core"]
                """
        )
        #expect(output.count == 2)
        let lines = output[0].lines
        let importLines = lines.prefix { $0.contains("import ") || $0.hasPrefix("#if") || $0 == "#endif" }
        #expect(Array(importLines.prefix(4)) == [
            "import Foundation",
            "@testable import Cuckoo",
            "@testable import App",
            "@testable import Core",
        ])
        let allImports = output.joined(separator: "\n").lines.filter { $0.contains("import ") }
        #expect(Set(allImports).count == allImports.count)
        #expect(allImports.count == importLines.filter { $0.contains("import ") }.count)
        #expect(!output[1].contains("import "))
    }

    /// Where a module's file imports another module that declares the same name, the name means the file's own
    /// module's, as in its source. The build plugin's `--declarations-list` passes the modules' other files, so the
    /// mocks import the own module's type by name even when the entry doesn't list the file declaring it.
    @Test
    func ownModuleTypesFromUnlistedFilesWinOverAnImport() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Accounts = ["Accounts/Repo.swift"], Savings = ["Savings/Repo.swift"] }
                testableImports = ["Cuckoo", "Accounts", "Savings"]
                """,
            extraFiles: [
                "Accounts/Entity.swift": "struct Entity {}\nstruct OnlyAccounts {}\n",
                "Accounts/Repo.swift": "protocol AccountsRepository {\n    func load() -> Entity\n}\n",
                "Savings/Entity.swift": "struct Entity {}\n",
                "Savings/Repo.swift": "import Accounts\nprotocol SavingsRepository {\n    func load() -> Entity\n}\n",
            ],
            splitModules: ["Accounts", "Savings"],
            declarations: ["Accounts/Entity.swift": "Accounts", "Savings/Entity.swift": "Savings", "Savings/Repo.swift": "Savings"]
        )
        let savings = try #require(output["Savings"])
        #expect(savings.contains("@testable import Accounts\n"))
        #expect(savings.contains("@testable import struct Savings.Entity\n"))
        #expect(!savings.contains("Accounts.Entity") && !savings.contains("OnlyAccounts"))
        // Accounts' file imports no other module, so its `Entity` isn't ambiguous and needs no import by name.
        let accounts = try #require(output["Accounts"])
        #expect(!accounts.contains("Savings") && !accounts.contains("import struct"))
    }

    /// An Xcode target renamed with `PRODUCT_MODULE_NAME`: the plugin guesses its module from the target's name,
    /// and a file the `sources` table lists puts the target's other files in the table's module.
    @Test
    func aGuessedModuleNameTakesTheTablesNameForItsFiles() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Accounts = ["Accounts/Repo.swift"], Savings = ["Savings/Repo.swift"] }
                testableImports = ["Cuckoo", "Accounts", "Savings"]
                """,
            extraFiles: [
                "Accounts/Entity.swift": "struct Entity {}\n",
                "Accounts/Repo.swift": "protocol AccountsRepository {\n    func load() -> Entity\n}\n",
                "Savings/Entity.swift": "struct Entity {}\n",
                "Savings/Repo.swift": "import Accounts\nprotocol SavingsRepository {\n    func load() -> Entity\n}\n",
            ],
            splitModules: ["Accounts", "Savings"],
            declarations: [
                "Accounts/Entity.swift": "Accounts",
                "Accounts/Repo.swift": "Accounts",
                "Savings/Entity.swift": "Savings_Feature",
                "Savings/Repo.swift": "Savings_Feature",
            ]
        )
        let savings = try #require(output["Savings"])
        #expect(savings.contains("@testable import struct Savings.Entity\n"))
        #expect(!savings.contains("Savings_Feature"))
    }

    @Test
    func aGuessThatIsATableModuleIsKept() {
        let sources = [
            Module.PluginSource(path: Path("/p/A/One.swift"), swiftModule: "A"),
            Module.PluginSource(path: Path("/p/A/Two.swift"), swiftModule: "A"),
            Module.PluginSource(path: Path("/p/C/Three.swift"), swiftModule: "C_Kit"),
            Module.PluginSource(path: Path("/p/C/Four.swift"), swiftModule: "C_Kit"),
        ]
        // `A/One.swift` listed under B leaves A alone, since A is one of the table's modules too.
        let renamed = Generator.declarationSources(sources, namedBy: ["/p/A/One.swift": "B", "/p/A/Five.swift": "A", "/p/C/Three.swift": "C"])
        #expect(renamed.map(\.swiftModule) == ["A", "A", "C", "C"])
    }

    /// A source's import of another module's type by name loses to its own module's type of that name.
    @Test
    func aScopedSourceImportOfAnOwnNameIsLeftOut() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Accounts = ["Accounts/*.swift"], Savings = ["Savings/*.swift"] }
                testableImports = ["Accounts", "Savings"]
                """,
            extraFiles: [
                "Accounts/Entity.swift": "struct Entity {}\n",
                "Savings/Repo.swift": "import struct Accounts.Entity\nstruct Entity {}\nprotocol SavingsRepository {\n    func load() -> Entity\n}\n",
            ],
            splitModules: ["Accounts", "Savings"]
        )
        let savings = try #require(output["Savings"])
        #expect(savings.contains("import struct Savings.Entity\n"))
        #expect(!savings.contains("Accounts.Entity"))
    }

    /// A member inherited from another module's protocol names that module's type, not the own one of that name.
    @Test
    func anInheritedMemberNamesItsModulesType() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Core = ["Core/*.swift"], Shop = ["Shop/*.swift"] }
                testableImports = ["Core", "Shop"]
                """,
            extraFiles: [
                "Core/Printer.swift": """
                    struct Receipt {}
                    protocol Printer {
                        func print(_ receipt: Receipt) -> [Receipt?]
                        func each(_ body: @escaping (Receipt) -> Void) throws
                        func make<Receipt>(_ value: Receipt) -> Receipt
                        func lines<T>(_ value: T) where T: Collection, T.Element == Receipt
                        var last: Receipt.Line? { get }
                    }
                    extension Receipt { struct Line {} }

                    """,
                "Shop/Register.swift": "import Core\nstruct Receipt {}\nprotocol Register: Printer {\n    func total(_ receipt: Receipt) -> Int\n}\n",
            ],
            splitModules: ["Core", "Shop"]
        )
        let shop = try #require(output["Shop"])
        #expect(shop.contains("func print(_ p0: Core::Receipt) -> [Core::Receipt?]"))
        #expect(shop.contains("func total(_ p0: Receipt) -> Int"))
        #expect(shop.contains("func make<Receipt> (_ p0: Receipt) -> Receipt"))
        #expect(shop.contains("var last: Core::Receipt.Line?"))
    }

    /// A name an enclosing scope declares means that type, so it stays as written.
    @Test
    func aNestedNameIsNotQualified() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Core = ["Core/*.swift"], Shop = ["Shop/*.swift"] }
                testableImports = ["Core", "Shop"]
                """,
            extraFiles: [
                "Core/Printer.swift": "struct Receipt {}\nenum Outer {\n    struct Receipt {}\n    protocol Printer {\n        func print(_ receipt: Receipt)\n    }\n}\nprotocol Scanner {\n    func scan() -> Receipt\n}\n",
                "Shop/Register.swift": "import Core\nstruct Receipt {}\nprotocol Register: Outer.Printer, Scanner {}\n",
            ],
            splitModules: ["Core", "Shop"]
        )
        let shop = try #require(output["Shop"])
        #expect(shop.contains("func print(_ p0: Receipt)"))
        #expect(shop.contains("func scan() -> Core::Receipt"))
    }

    /// A module selector names a module that declares a type of its own name too.
    @Test
    func aModuleNamedLikeATypeIsSelected() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Core = ["Core/*.swift"], Shop = ["Shop/*.swift"] }
                testableImports = ["Core", "Shop"]
                """,
            extraFiles: [
                "Core/Printer.swift": "struct Core {}\nstruct Receipt {}\nprotocol Printer {\n    func print(_ receipt: Receipt)\n}\n",
                "Shop/Register.swift": "import Core\nstruct Receipt {}\nprotocol Register: Printer {}\n",
            ],
            splitModules: ["Core", "Shop"]
        )
        let shop = try #require(output["Shop"])
        #expect(shop.contains("func print(_ p0: Core::Receipt)"))
    }

    /// A module that reads the name as the parent's module does keeps it as written, so its own override matches.
    @Test
    func aModuleWithoutTheNameKeepsItAsWritten() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Core = ["Core/*.swift"], Shop = ["Shop/*.swift"], App = ["App/*.swift"] }
                testableImports = ["Core", "Shop", "App"]
                """,
            extraFiles: [
                "Core/Printer.swift": "struct Receipt {}\nclass BasePrinter {\n    func print(_ receipt: Receipt) {}\n}\n",
                "Shop/Receipt.swift": "struct Receipt {}\n",
                "App/App.swift": "import Core\nclass AppPrinter: BasePrinter {\n    override func print(_ receipt: Receipt) {}\n}\n",
            ],
            splitModules: ["Core", "Shop", "App"]
        )
        let app = try #require(output["App"])
        #expect(app.matches(of: "override func print(_ p0: Receipt)").count == 1)
        #expect(!app.contains("Core::"))
    }

    /// Constraints and associated types name the parent module's types, but not what a parent's associated type is.
    @Test
    func constraintsAndAssociatedTypesNameTheirModulesTypes() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Core = ["Core/*.swift"], Shop = ["Shop/*.swift"] }
                testableImports = ["Core", "Shop"]
                """,
            extraFiles: [
                "Core/Store.swift": """
                    protocol Entity {}
                    struct Item {}
                    protocol Repository {
                        associatedtype Model: Entity
                        associatedtype Item
                    }
                    protocol Store: Repository {
                        func add<T: Entity>(_ value: T)
                        func item(_ item: Item) -> Model
                    }

                    """,
                "Shop/Shop.swift": "import Core\nprotocol Entity {}\nstruct Item {}\nprotocol ShopStore: Store {}\n",
            ],
            splitModules: ["Core", "Shop"]
        )
        let shop = try #require(output["Shop"])
        #expect(shop.contains("func add<T: Core::Entity>"))
        #expect(shop.contains("Model: Core::Entity"))
        #expect(shop.contains("func item(_ p0: Item) -> Model"))
        #expect(!shop.contains("Core::Item"))
    }

    /// One output file imports every module: an inherited member selects its module's type where the inheriting
    /// module declares the name too. (The inheriting module's own members stay ambiguous there, which is why the
    /// docs advise an entry for each module.)
    @Test
    func aJoinedFileSelectsAnInheritedMembersModule() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { A = ["A/*.swift"], B = ["B/*.swift"] }
                testableImports = ["A", "B"]
                """,
            extraFiles: [
                "A/Base.swift": "public struct Item {}\npublic protocol Base {\n    func handle(_ item: Item) -> Int\n}\n",
                "B/Child.swift": "import A\npublic struct Item {}\npublic protocol Child: Base {}\n",
            ],
            splitModules: []
        )
        let joined = try #require(output[""])
        #expect(joined.contains("func handle(_ p0: A::Item) -> Int"))
    }

    /// A protocol's associated type constraints select the parent module's types.
    @Test
    func anAssociatedTypesWhereClauseSelectsItsModulesType() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Core = ["Core/*.swift"], Shop = ["Shop/*.swift"] }
                testableImports = ["Core", "Shop"]
                """,
            extraFiles: [
                "Core/Ledger.swift": "struct Receipt {}\nprotocol Ledger {\n    associatedtype Entries: Collection where Entries.Element == Receipt\n}\n",
                "Shop/Shop.swift": "import Core\nstruct Receipt {}\nprotocol ShopLedger: Ledger {}\n",
            ],
            splitModules: ["Core", "Shop"]
        )
        let shop = try #require(output["Shop"])
        #expect(shop.contains("Entries.Element == Core::Receipt"))
        #expect(!shop.contains("Entries.Element == Receipt"))
    }

    /// A class's override written `Core.Receipt` implements the selected `Core::Receipt` requirement, and a
    /// superclass's `final` member written `Receipt` still hides it.
    @Test
    func anOverrideWrittenQualifiedMatchesTheSelectedMember() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Core = ["Core/*.swift"], Shop = ["Shop/*.swift"] }
                testableImports = ["Core", "Shop"]
                """,
            extraFiles: [
                "Core/Printer.swift": """
                    struct Receipt {}
                    class BasePrinter {
                        func print(_ receipt: Receipt) {}
                        final func stamp(_ receipt: Receipt) {}
                    }
                    protocol Stamping {
                        func stamp(_ receipt: Receipt)
                    }

                    """,
                "Shop/Shop.swift": "import Core\nstruct Receipt {}\nclass ShopPrinter: BasePrinter, Stamping {\n    override func print(_ receipt: Core.Receipt) {}\n}\n",
            ],
            splitModules: ["Core", "Shop"]
        )
        let shop = try #require(output["Shop"])
        #expect(shop.matches(of: "override func print(").count == 1)
        #expect(!shop.contains("func stamp("))
    }

    /// A member inherited from another module names that module's type with a module selector.
    @Test
    func aSelectedModuleNamesAnInheritedMembersType() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Core = ["Core/*.swift"], Shop = ["Shop/*.swift"] }
                testableImports = ["Core", "Shop"]
                """,
            extraFiles: [
                "Core/Printer.swift": "public struct Receipt {}\npublic protocol Printer {\n    func print(_ receipt: Receipt)\n}\n",
                "Shop/Shop.swift": "import Core\npublic struct Receipt {}\npublic protocol Register: Printer {}\n",
            ],
            splitModules: ["Core", "Shop"]
        )
        let shop = try #require(output["Shop"])
        #expect(shop.contains("\n    func print(_ p0: Core::Receipt)"))
        #expect(shop.contains("@testable import Core\n"))
    }

    /// A grandparent's name keeps the module that declares it, through a parent module that only refines it.
    @Test
    func aGrandparentsNameSelectsItsDeclaringModule() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Models = ["Models/*.swift"], Kit = ["Kit/*.swift"], Mid = ["Mid/*.swift"], Shop = ["Shop/*.swift"] }
                testableImports = ["Models", "Kit", "Mid", "Shop"]
                """,
            extraFiles: [
                "Models/Money.swift": "struct Money {}\n",
                "Kit/Paying.swift": "import Models\nprotocol Paying {\n    func pay() -> Money\n}\n",
                "Mid/Caching.swift": "import Kit\nprotocol Caching: Paying {}\n",
                "Shop/Shop.swift": "import Mid\nstruct Money {}\nprotocol ShopCaching: Caching {}\n",
            ],
            splitModules: ["Models", "Kit", "Mid", "Shop"]
        )
        let shop = try #require(output["Shop"])
        #expect(shop.contains("func pay() -> Models::Money"))
    }

    /// An SPI type's import by name carries its groups, which the module's import has only where a mocked declaration
    /// uses them: without them, Swift says the type doesn't exist in the module.
    @Test
    func anSPITypesScopedImportCarriesItsGroups() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { App = ["App/*.swift"], Core = ["Core/*.swift"] }
                testableImports = ["App"]
                imports = ["Core"]
                """,
            extraFiles: ["Core/Stamp.swift": "@_spi(Ledger) @_spi(Tools) public struct Stamp {}\n#if DEBUG\n@_spi(Ledger) public enum Trace {}\n#endif\n"]
        )
        let imports = scopedImports(in: output.joined())
        #expect(imports.contains("@_spi(Ledger) @_spi(Tools) import struct Core.Stamp"))
        #expect(imports.contains("@_spi(Ledger) import enum Core.Trace"))
        #expect(imports.contains("import protocol Core.Store"))
        // No mocked declaration uses the groups, so the module's own import has none.
        #expect(output.joined().contains("\nimport Core\n"))
    }

    /// A module the Cuckoofile imports without `@testable` shows the mocks only its public declarations, and only its
    /// `open` classes and members can be overridden there: a mock overrides those, and says which it leaves out.
    @Test
    func aModuleImportedWithoutTestableKeepsItsOpenMembers() async throws {
        let core = """
            open class Ledger {
                public init() {}
                init(seed: Int) {}
                open func balance() -> Int { 0 }
                open var name: String { "" }
                public func owner() -> String { "" }
                public var count: Int { 0 }
                func audit() {}
            }
            public class Vault {
                public init() {}
                public func open() {}
            }
            protocol Hidden {
                func run()
            }
            public protocol Shown {
                func run()
            }
            """
        let moduleKeys = """
            sources = { Core = ["Core/*.swift"] }
            imports = ["Core"]
            """
        var output: [String] = []
        let printed = try await capturingOutput {
            output = try await generate(moduleKeys: moduleKeys, extraFiles: ["Core/Ledger.swift": core])
        }
        let joined = output.joined()
        #expect(joined.contains("override func balance() -> Int"))
        #expect(joined.contains("override var name: String"))
        #expect(!joined.contains("func owner()"))
        #expect(!joined.contains("var count"))
        #expect(!joined.contains("func audit()"))
        #expect(joined.contains("    // - 'owner' isn't `open`, and Core is imported without `@testable`."))
        #expect(joined.contains("    // - 'count' isn't `open`, and Core is imported without `@testable`."))
        #expect(!joined.contains("audit"))
        #expect(!joined.contains("MockVault"))
        #expect(!joined.contains("MockHidden"))
        #expect(joined.contains("class MockShown"))
        #expect(printed.contains("'Vault' isn't mocked: it isn't `open`, and the Cuckoofile imports Core without `@testable`"))
        #expect(printed.contains("'Hidden' isn't mocked: it's internal, and the Cuckoofile imports Core without `@testable`"))

        // With `@testable`, every member is mocked, and so is every type.
        let testable = try await generate(moduleKeys: """
            sources = { Core = ["Core/*.swift"] }
            testableImports = ["Core"]
            """, extraFiles: ["Core/Ledger.swift": core]).joined()
        #expect(testable.contains("override func owner() -> String"))
        #expect(testable.contains("override func audit()"))
        #expect(testable.contains("class MockVault"))
        #expect(testable.contains("class MockHidden"))
    }

    /// What a module imported without `@testable` hides is judged member by member: a member inherited from it by a
    /// class of a testable module isn't overridden unless it's `open`, a setter the mocks can't see leaves the property
    /// read-only, a nested `open` class of a public type is mocked, a constant isn't listed, and the plain import of
    /// the module gets the `@_spi` groups its mocked members use.
    @Test
    func aModuleImportedWithoutTestableIsJudgedMemberByMember() async throws {
        let core = """
            open class Base {
                public init() {}
                open func a() {}
                public func b() {}
                open internal(set) var counter = 0
                public let id = 1
            }
            public struct Outer {
                open class Nested {
                    public init() {}
                    open func run() {}
                }
            }
            public protocol Secret {
                @_spi(Tools) func reveal()
            }
            """
        let output = try await generate(
            moduleKeys: """
                sources = { Core = ["Core/*.swift"], App = ["App/*.swift"] }
                imports = ["Core"]
                testableImports = ["App"]
                """,
            extraFiles: ["Core/Base.swift": core, "App/Sub.swift": "import Core\nclass Sub: Base {\n    func c() {}\n}\n"]
        ).joined()
        let sub = try #require(output.firstRange(of: "class MockSub"))
        #expect(output[sub.lowerBound...].contains("override func c()"))
        #expect(output[sub.lowerBound...].contains("override func a()"))
        #expect(!output[sub.lowerBound...].contains("func b()"))
        #expect(output[sub.lowerBound...].contains("// - 'b' isn't `open`, and Core is imported without `@testable`."))
        #expect(!output.contains("'id' isn't"))
        // The counter's setter isn't visible: the mock overrides only its getter.
        #expect(output.contains("var counter: Cuckoo.ClassToBeStubbedReadOnlyProperty<MockBase, Int,"))
        #expect(output.contains("final class MockNested: Nested,"))
        #expect(output.contains("@_spi(Tools) import Core\n"))
    }

    /// A class declaring a designated initializer the mocks can't see inherits none of its superclass's, so under a
    /// default isolation its mock overrides none.
    @Test
    func anInvisibleDesignatedInitializerIsntOverridden() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Core = ["Core/*.swift"] }
                imports = ["Core"]

                [modules.Mocks.options]
                defaultIsolation = "MainActor"
                """,
            extraFiles: ["Core/Base.swift": """
                open class Base {
                    public nonisolated init(y: Int) {}
                    open func f() {}
                }
                open class Derived: Base {
                    nonisolated override init(y: Int) { super.init(y: y) }
                    nonisolated init(q: Int) { super.init(y: q) }
                    open func g() {}
                }
                """]
        ).joined()
        let base = try #require(output.firstRange(of: "class MockBase"))
        let derived = try #require(output.firstRange(of: "class MockDerived"))
        #expect(output[base.lowerBound..<derived.lowerBound].contains("nonisolated override init(y p0: Int)"))
        #expect(!output[derived.lowerBound...].contains("override init"))
    }

    /// The sources of a test target's mocks from three modules, as a SwiftPM package with `InternalImportsByDefault`
    /// lays them out (from a report against 3.0.0-beta.9): a public protocol whose file publicly imports an SDK
    /// module it needs only elsewhere, a public protocol naming no SDK type, and an internal one refining another
    /// module's public protocol.
    private let threeModules = [
        "Formatting/Formatting.swift": """
            public import Foundation
            public import SwiftUI
            public protocol Formatting: Sendable {
                var locale: Locale { get }
                func amount(_ amount: Decimal) -> String
            }
            public extension EnvironmentValues {
                @Entry var formatting: (any Formatting)? = nil
            }
            """,
        "Persistence/Persisting.swift": "public import Foundation\npublic protocol Persisting: Sendable {\n    func read(_ fileName: String) throws -> Data\n}\n",
        "Storage/EncryptedStoring.swift": "import Foundation\nimport Persistence\nprotocol EncryptedStoring: Persistence.Persisting {\n    func save(_ content: Data) throws\n}\n",
        "Storage/Pinging.swift": "public protocol Pinging: AnyObject, Sendable {\n    func ping(id: String) async throws\n}\n",
    ]

    private func generateThreeModules(imports: String) async throws -> [String: String] {
        try await generate(
            moduleKeys: """
                sources = { Formatting = ["Formatting/*.swift"], Persistence = ["Persistence/*.swift"], Storage = ["Storage/*.swift"] }
                \(imports)
                """,
            extraFiles: threeModules,
            splitModules: ["Formatting", "Persistence", "Storage"]
        )
    }

    /// Mocks are internal, so none of their imports is public, whichever list names the source modules, and a
    /// public import of the sources isn't repeated.
    @Test(arguments: [
        #"imports = ["Foundation"]\#ntestableImports = ["Formatting", "Persistence", "Storage"]"#,
        #"imports = ["Foundation", "Formatting"]\#ntestableImports = ["Persistence", "Storage"]"#,
    ])
    func noImportIsPublic(imports: String) async throws {
        let output = try await generateThreeModules(imports: imports)
        for name in ["Formatting", "Persistence", "Storage"] {
            let file = try #require(output[name])
            #expect(file.contains("class Mock"))
            #expect(!file.contains("public "))
        }
        #expect(try #require(output["Formatting"]).contains("import Formatting\n"))
    }

    private func scopedImports(in output: String) -> [String] {
        output.lines.filter { line in
            line.hasPrefix("#if") || ["struct", "class", "enum", "protocol", "typealias"].contains { line.contains("import \($0) ") }
        }
    }

    private func generate(
        moduleKeys: String,
        sourceModuleName: String? = nil,
        extraFiles: [String: String] = [:],
        singleFileOutput: Bool = true
    ) async throws -> [String] {
        let module = try await module(moduleKeys: moduleKeys, sourceModuleName: sourceModuleName, extraFiles: extraFiles)
        defer { try? FileManager.default.removeItem(at: module.directory) }
        return try await Generator.generate(for: module.module, singleFileOutput: singleFileOutput, verbose: false).map(\.contents)
    }

    /// The split output's contents by Swift module, and the rest under "".
    /// - Parameter declarations: the files passed as `--declarations-list` lines, with their modules.
    private func generate(moduleKeys: String, extraFiles: [String: String], splitModules: [String], declarations: [String: String] = [:]) async throws -> [String: String] {
        let module = try await module(moduleKeys: moduleKeys, extraFiles: extraFiles, declarations: declarations)
        defer { try? FileManager.default.removeItem(at: module.directory) }
        let output = try await Generator.generateSplit(for: module.module, splitModules: splitModules, verbose: false)
        return output.byModule.merging(["": output.rest]) { $1 }
    }

    private func module(
        moduleKeys: String,
        sourceModuleName: String? = nil,
        extraFiles: [String: String] = [:],
        declarations: [String: String] = [:]
    ) async throws -> (module: Module, directory: URL) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "CuckooScopedImports-\(UUID().uuidString)")
        for (path, source) in files.merging(extraFiles, uniquingKeysWith: { $1 }) {
            let url = directory.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try source.write(to: url, atomically: true, encoding: .utf8)
        }
        let modules = try Cuckoofile.modules(
            from: """
                [modules.Mocks]
                output = "Mocks.swift"
                \(moduleKeys)
                """,
            configurationPath: Path(directory.appending(path: "Cuckoofile.toml").path(percentEncoded: false)),
            overriddenOutput: nil,
            requestedModuleName: nil,
            sourceModule: sourceModuleName.map { Module.SourceModule(name: $0, directory: Path(directory.appending(path: $0).path(percentEncoded: false))) },
            declarationSources: declarations.map { path, swiftModule in
                Module.PluginSource(path: Path(directory.appending(path: path).path(percentEncoded: false)), swiftModule: swiftModule)
            }
        )
        return (try #require(modules.first), directory)
    }
}
