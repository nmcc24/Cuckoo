import Testing
@testable import CuckooGenerator

/// The plugin's line-by-line reading of a Cuckoofile, which finds the entries without a TOML parser.
struct CuckoofileScanTests {
    @Test
    func modulesComeFromTablesDottedKeysAndInlineTables() {
        let names = cuckoofileModuleNames(in: """
            modules.Kit.imports = ["Foundation"]

            [modules.App]
            sources = ["App/*.swift"]

            [modules.App.options]
            keepDocumentation = true

            [modules]
            Tools = { sources = ["Tools/*.swift"] }

            [modules."Quoted.Name"]
            """)
        #expect(names == ["App", "Tools", "Kit", "Quoted.Name"])
    }

    /// The plugin gives each Swift module the table form of `sources` names a mocks file of its own.
    @Test
    func sourceModulesComeFromTheSourcesTable() {
        let configuration = """
            [modules.Inline]
            sources = { App = ["App/*.swift"], "Core" = ["Core/*.swift"] } # App and Core

            [modules.Table.sources]
            Kit = ["Kit/*.swift"]
            Shared = [
                "Shared/*.swift",
            ]

            [modules.Dotted]
            sources.Feature = ["Feature/*.swift"]
            sources.Domain = ["Domain/*.swift"]

            [modules.Array]
            sources = ["App/*.swift"]
            """
        #expect(cuckoofileSourceModules(of: "Inline", in: configuration) == ["App", "Core"])
        #expect(cuckoofileSourceModules(of: "Table", in: configuration) == ["Kit", "Shared"])
        #expect(cuckoofileSourceModules(of: "Dotted", in: configuration) == ["Feature", "Domain"])
        #expect(cuckoofileSourceModules(of: "Array", in: configuration).isEmpty)
        #expect(cuckoofileSourceModules(of: "Missing", in: configuration).isEmpty)
    }

    @Test
    func commentsAndStringsDontHideOrAddEntries() {
        let names = cuckoofileModuleNames(in: #"""
            # [modules.Commented]
            [modules.A] # a comment
            header = """
            [modules.InsideString]
            """
            [modules.B]
            """#)
        #expect(names == ["A", "B"])
    }

    private static let delimiter = String(repeating: "\"", count: 3)
    static let closingLines: [(line: String, closes: Bool)] = [
        ("x \\\\" + delimiter, true),          // x \\"""
        ("x \\" + delimiter, false),             // x \"""
        ("x \\\"" + delimiter, true),           // x \""""
        ("x " + delimiter, true),                // x """
        ("x \"\"" + delimiter, true),            // x """""
        ("x \"\" y", false),
    ]

    /// A basic multi-line string closes at three quotes that aren't escaped: `\"""` is an escaped quote and two
    /// more, `\\"""` an escaped backslash and the delimiter, and `""""` a quote and the delimiter.
    @Test(arguments: closingLines)
    func multilineBasicStringCloses(line: String, closes: Bool) {
        #expect(closesMultilineString(Substring(line), delimiter: "\"") == closes)
    }

    @Test
    func multilineLiteralStringHasNoEscapes() {
        #expect(closesMultilineString(#"x \'''"#, delimiter: "'"))
    }

    @Test
    func entriesAfterAnEscapedClosingAreRead() {
        let names = cuckoofileModuleNames(in: #"""
            [modules.A]
            header = """
            x \\"""
            [modules.B]
            """#)
        #expect(names == ["A", "B"])
    }

    @Test
    func sourcesAreFoundInEachSpelling() {
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: "[modules.App]\nsources = [\"a.swift\"]"))
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: "[modules]\nApp = { sources = [\"a.swift\"] }"))
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: "modules.App.sources = [\"a.swift\"]"))
        #expect(!cuckoofileEntry(named: "App", listsSourcesIn: "[modules.App]\nimports = [\"Foundation\"]"))
        #expect(!cuckoofileEntry(named: "App", listsSourcesIn: "[modules.Other]\nsources = [\"a.swift\"]"))
    }

    /// An entry that no target can generate, such as a misspelled target, is a warning naming it.
    @Test
    func entriesNoTargetUsesAreNamed() {
        #expect(unusedCuckoofileEntriesWarning(entries: ["App", "AppTests"], usableNames: ["App", "AppTests", "Kit"]) == nil)
        let warning = unusedCuckoofileEntriesWarning(entries: ["App", "Netwrk"], usableNames: ["App", "AppTests", "Network"])
        #expect(warning?.hasPrefix("The Cuckoofile's entry 'Netwrk' names no target") == true)
    }

    /// A target that the target using Cuckoo reaches only through another target gets no mocks, so its entry warns,
    /// even when it's a target of the same package; so does a target that doesn't depend on Cuckoo.
    @Test
    func onlyDirectDependenciesOfTargetsUsingCuckooAreUsable() {
        let names = usableEntryNames(of: [
            ScannedTarget(name: "Core", dependsOnCuckoo: false, dependencies: []),
            ScannedTarget(name: "Feature", dependsOnCuckoo: false, dependencies: ["Core"]),
            ScannedTarget(name: "FeatureTests", dependsOnCuckoo: true, dependencies: ["Feature", "Cuckoo"]),
            ScannedTarget(name: "Mocks", dependsOnCuckoo: true, dependencies: ["Cuckoo"]),
        ])
        #expect(names == ["Feature", "FeatureTests", "Mocks", "Cuckoo"])
        let warning = unusedCuckoofileEntriesWarning(entries: ["Feature", "Core", "FeatureTests"], usableNames: names)
        #expect(warning?.contains("'Core'") == true)
        #expect(warning?.contains("'Feature'") == false)
        #expect(warning?.contains("direct dependency of the test target") == true)
    }

    /// The whole `modules` table on one line, quoted keys with escaped quotes, and three quotes inside a one-line
    /// string, which open no multi-line string.
    @Test
    func inlineModulesTablesEscapedKeysAndQuotesInStrings() {
        let configuration = #"""
            modules = { App = { sources = ["App/*.swift"] }, "My App" = { imports = ["Foundation"] } }
            [modules."Shop \"Tests\""]
            note = '"""'
            [modules.After]
            """#
        #expect(cuckoofileModuleNames(in: configuration) == ["App", "My App", #"Shop "Tests""#, "After"])
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: configuration))
        // A comment after the table, and a `#` inside a multi-line string's first line, are neither entries nor
        // comments that hide the string's end.
        #expect(cuckoofileModuleNames(in: "modules = {} # { X = 1 }") == [])
        #expect(cuckoofileModuleNames(in: #"""
            x = """a" # """
            [modules.H]
            """#) == ["H"])
    }

    /// An entry named after a module whose target has another name, as `My_Core` is `My-Core`'s, is told the
    /// target's name, quoted where TOML needs it.
    @Test
    func entryNamedAfterAModuleIsToldTheTargetName() throws {
        let warning = try #require(unusedCuckoofileEntriesWarning(entries: ["My_Core"], usableNames: ["My-Core", "AppTests"], modulesTargets: ["My_Core": "My-Core"]))
        #expect(warning == "The entry 'My_Core' names the module of the target 'My-Core': an entry is named after the target, [modules.My-Core].")
        let spaced = try #require(unusedCuckoofileEntriesWarning(entries: ["More_Tests"], usableNames: ["More Tests"], modulesTargets: ["More_Tests": "More Tests"]))
        #expect(spaced.hasSuffix(#"[modules."More Tests"]."#))
    }

}
