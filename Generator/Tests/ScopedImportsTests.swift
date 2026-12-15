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
        // `Store` is public, so its mock is, and the joined file imports every module publicly.
        #expect(scopedImports(in: joined) == [
            "@testable public import struct App.Namespace",
            "@testable public import protocol App.Screen",
            "@testable public import protocol Core.Store",
            "@testable public import class Core.Cache",
            "@testable public import typealias Core.Key",
            "#if (os(macOS))",
            "@testable public import enum Core.Platform",
            "#if !(os(macOS)) && (DEBUG)",
            "@testable public import enum Core.DebugPlatform",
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
        #expect(core.contains("@testable public import Core\n"))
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
    /// imports and modules come along, publicly where the mock is public. A module the file imports for other
    /// reasons stays plain, as a public import nothing public uses is a warning. A name the file's own module
    /// declares is imported by name from that module only, as its declaration hides another module's in the source.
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
        #expect(child.contains("@testable public import Models\n"))
        // The mock names no type of Kit: its import is plain.
        #expect(child.contains("@testable import Kit\n"))
        #expect(child.contains("@testable import App\n"))
        #expect(child.contains("@testable public import Child\n"))
        #expect(child.contains("import struct Child.Namespace\n"))
        #expect(!child.contains("App.Namespace"))
        #expect(child.contains("class MockChild"))
    }

    /// Without a testable import, only the public types are visible, and they're imported with the module's access level.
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
        // `Store` is public, so its mock is, and the joined file imports App publicly.
        #expect(scopedImports(in: output.joined()) == [
            "@testable public import struct App.Namespace",
            "@testable public import protocol App.Screen",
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
            "@testable public import Cuckoo",
            "@testable public import App",
            "@testable public import Core",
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

    /// An entry of one module keeps its testable imports, public as in one file, where its public mocks can name
    /// their types: under `InternalImportsByDefault`, a plain import of a module a public mock names fails.
    @Test
    func aSingleModuleEntryKeepsItsTestableImportsPublic() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Kit = ["Kit/*.swift"] }
                testableImports = ["Kit", "Models"]
                """,
            extraFiles: ["Kit/Base.swift": "import Models\npublic protocol Base {\n    func pay() -> Money\n}\n"],
            splitModules: []
        )
        let rest = try #require(output[""])
        #expect(rest.contains("@testable public import Kit\n@testable public import Models\n"))
    }

    /// A parent's public import is public in the mocks that inherit its members.
    @Test
    func aParentsPublicImportStaysPublic() async throws {
        let output = try await generate(
            moduleKeys: """
                sources = { Kit = ["Kit/*.swift"], Child = ["Child/*.swift"] }
                testableImports = ["Kit", "Child"]
                """,
            extraFiles: [
                "Kit/Base.swift": "public import Models\npublic protocol Base {\n    func pay() -> Money\n}\n",
                "Child/Child.swift": "import Kit\npublic protocol Child: Base {\n    func count() -> Int\n}\n",
            ],
            splitModules: ["Kit", "Child"]
        )
        let child = try #require(output["Child"])
        #expect(child.contains("public import Models\n"))
        #expect(child.contains("@testable import Kit\n"))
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
        #expect(shop.contains("func print(_ p0: Core.Receipt) -> [Core.Receipt?]"))
        #expect(shop.contains("func total(_ p0: Receipt) -> Int"))
        #expect(shop.contains("func make<Receipt> (_ p0: Receipt) -> Receipt"))
        #expect(shop.contains("var last: Core.Receipt.Line?"))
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
        #expect(shop.contains("func scan() -> Core.Receipt"))
    }

    /// A module that declares a type of its own name can't be named in front of its types: they stay as written.
    @Test
    func aModuleNamedLikeATypeIsNotQualified() async throws {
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
        #expect(shop.contains("func print(_ p0: Receipt)"))
        #expect(!shop.contains("Core.Receipt"))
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
        // The mock's override and the stub's.
        #expect(app.matches(of: "override func print(_ p0: Receipt)").count == 2)
        #expect(!app.contains("p0: Core.Receipt"))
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
        #expect(shop.contains("func add<T: Core.Entity>"))
        #expect(shop.contains("Model: Core.Entity"))
        #expect(shop.contains("func item(_ p0: Item) -> Model"))
        #expect(!shop.contains("Core.Item"))
    }

    private func scopedImports(in output: String) -> [String] {
        output.lines.filter { line in
            line.hasPrefix("#if") || ["struct", "class", "enum", "protocol", "typealias"].contains { line.contains("import \($0) ") }
        }
    }

    private func generate(
        moduleKeys: String,
        sourceModuleName: String? = nil,
        singleFileOutput: Bool = true
    ) async throws -> [String] {
        let module = try await module(moduleKeys: moduleKeys, sourceModuleName: sourceModuleName)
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
