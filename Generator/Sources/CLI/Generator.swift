import RegexBuilder
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import SwiftParser
import SwiftSyntax

final class Generator {
    
    struct GeneratedFile {
        let path: Path
        let contents: String
    }

    /// A module's sources, crawled and filtered down to the files with something to mock.
    private struct PreparedModule: Sendable {
        let module: Module
        let files: [FileRepresentation]
        /// Every type the sources of a known Swift module declare, which the generated files import by name.
        let typesByModule: [String: [TopLevelType]]
        /// Every type the entry's modules declare, and the types of their imports named like one, as far as the build
        /// plugin passes their files.
        let moduleTypes: [String: [TopLevelType]]
        /// The default values the module's mocks build themselves.
        let defaults: GeneratedDefaults
        /// The files that declare a public top-level typealias, which a public mock may name or expand.
        let publicTypealiasFiles: Set<String>
        /// The Swift module of each file, by its path, where it's known.
        let swiftModules: [String: String]
        /// Every source file, before the settings filter its types, by path: a mock inherits from them too.
        let sourceFiles: [String: FileRepresentation]
        /// The paths of the files declaring each protocol and class, by qualified name.
        let declaringPaths: [String: [String]]
        /// The entry's modules whose every file the build plugin passes, so their types are all known.
        let completeModules: Set<String>
        /// What the typealiases the sources declare stand for, by name: see ``Generator/aliasedNames(in:moduleTypes:)``.
        let aliasedNames: [String: Set<String>]

        /// Of `candidates`, the modules that the public declarations of `mocks` use, so their imports must be public.
        func usedPublicly(
            _ candidates: Set<String>,
            by mocks: String,
            in files: [FileRepresentation],
            ownModule: String? = nil,
            visibleModules: Set<String>? = nil
        ) -> Set<String> {
            Generator.usedPublicly(
                candidates,
                by: PublicNames(in: mocks),
                moduleTypes: moduleTypes,
                knownModules: knownModules(importedBy: files),
                aliasedNames: aliasedNames,
                memberTypealiases: Generator.memberTypealiases(in: files),
                ownModule: ownModule,
                visibleModules: visibleModules
            )
        }

        private func knownModules(importedBy files: [FileRepresentation]) -> Set<String> {
            Generator.knownModules(complete: completeModules, entry: Set(swiftModules.values), importedBy: files)
        }

        /// The modules a public mock of `files` can name: see ``Generator/publicModules(in:module:sourceModules:publicTypealiasFiles:)``.
        func publicModules(in files: [FileRepresentation]) -> Set<String> {
            Generator.publicModules(in: files, module: module, sourceModules: Set(swiftModules.values), publicTypealiasFiles: publicTypealiasFiles)
        }

        /// The imports the mocks of `files` need, each once.
        ///
        /// Where `files` all belong to one Swift module the entry knows, their mocks import what that module's sources
        /// see, so a type that two of the entry's modules declare means in the mocks what it means in the source. The
        /// entry's other modules are left out unless the files, or the files declaring the parents they inherit
        /// members from, import them, and those files' imports are added. That module's types that another import
        /// also declares are imported by name, as its own declarations hide the others in its source.
        /// - Parameter mocks: the mocks' code, whose public declarations tell which imports must be public.
        func imports(for files: [FileRepresentation], mocks: String) -> String {
            guard let scope = moduleScope(of: files) else {
                return FileHeaderHandler.imports(
                    for: files,
                    imports: module.imports,
                    publicImports: module.publicImports,
                    testableImports: module.testableImports,
                    publicModules: usedPublicly(publicModules(in: files), by: mocks, in: files),
                    typesByModule: typesByModule
                )
            }
            func kept(_ module: String) -> Bool {
                !scope.excluded.contains(module)
            }
            let ownTypes = moduleTypes[scope.own] ?? []
            // The other modules the mocks import, whose types the names in them may mean.
            let importedModules = Set(module.testableImports + module.imports + module.publicImports)
                .union(scope.importing.flatMap(\.imports).map(\.module))
                .filter(kept)
                .subtracting([scope.own])
            // Public as in one file, where the public mocks can name a module's types, but only where their public
            // declarations do: a public import that none uses is a warning. A name the own module declares too means
            // the own module's. Only the public mocks' parents add theirs, as an internal mock's members aren't public.
            let publicModules = usedPublicly(
                publicModules(in: files + parentFiles(of: files, own: scope.own, publicOnly: true)).filter(kept),
                by: mocks,
                in: scope.importing,
                ownModule: scope.own,
                visibleModules: importedModules.union([scope.own])
            )
            // The own module's types that another import declares too, also in files the entry doesn't list.
            let otherNames = Set(importedModules.flatMap { moduleTypes[$0] ?? [] }.map(\.name))
            let listedOwnTypes = typesByModule[scope.own] ?? []
            let clashingOwnTypes = ownTypes.filter { type in
                otherNames.contains(type.name) && !listedOwnTypes.contains { $0.name == type.name }
            }
            var scopedTypes = typesByModule
            scopedTypes[scope.own] = listedOwnTypes + clashingOwnTypes
            return FileHeaderHandler.imports(
                for: files,
                sourceImports: scope.importing.flatMap(\.imports),
                imports: module.imports.filter(kept),
                publicImports: module.publicImports.filter(kept),
                testableImports: module.testableImports.filter(kept),
                publicModules: publicModules,
                typesByModule: scopedTypes,
                ownModule: scope.own
            )
        }

        /// Where `files` all belong to one Swift module the entry knows: that module, the files and those declaring the
        /// parents they inherit from, and the entry's other modules, which none of those import. Nil when the files
        /// belong to several modules, or to none the entry knows.
        private func moduleScope(of files: [FileRepresentation]) -> (own: String, importing: [FileRepresentation], excluded: Set<String>)? {
            let modules = Set(files.map { swiftModules[$0.file.path.standardRawValue] })
            guard modules.count == 1, let own = modules.first ?? nil else { return nil }
            let parents = parentFiles(of: files, own: own)
            let importing = files + parents
            let parentModules = parents.compactMap { swiftModules[$0.file.path.standardRawValue] }
            let used = Set(importing.flatMap(\.imports).map(\.module)).union(parentModules).union([own])
            return (own, importing, Set(swiftModules.values).subtracting(used))
        }

        /// The files of other modules declaring the protocols and classes the types of `files` inherit from, directly or
        /// through others: their members are in the mocks, written with what those files import. A name declared in
        /// `own` means that declaration, as it does in the source.
        /// - Parameter publicOnly: whether to follow only the public and open types' parents, whose members are public
        ///   in the mocks.
        private func parentFiles(of files: [FileRepresentation], own: String, publicOnly: Bool = false) -> [FileRepresentation] {
            let sourceModules = Set(swiftModules.values)
            var visited = Set(files.map(\.file.path.standardRawValue))
            var parents: [FileRepresentation] = []
            var names = files.flatMap { inheritedNames(in: $0, publicOnly: publicOnly) }
            while let name = names.popLast() {
                let components = name.split(separator: ".").map(String.init)
                // `DomainA.Base` names the module; `Base` is the source's own module's if it declares one.
                let candidates: [String]
                if components.count > 1, let first = components.first, sourceModules.contains(first) {
                    let qualified = components.dropFirst().joined(separator: ".")
                    candidates = (declaringPaths[qualified] ?? []).filter { swiftModules[$0] == first }
                } else {
                    let paths = declaringPaths[name] ?? []
                    let ownPaths = paths.filter { swiftModules[$0] == own }
                    candidates = ownPaths.isEmpty ? paths : ownPaths
                }
                for path in candidates where visited.insert(path).inserted {
                    guard let file = sourceFiles[path] else { continue }
                    parents.append(file)
                    names += inheritedNames(in: file, publicOnly: publicOnly)
                }
            }
            return parents
        }

        /// The names the protocols and classes of `file` inherit from, without generic arguments.
        private func inheritedNames(in file: FileRepresentation, publicOnly: Bool) -> [String] {
            file.tokens.filter { !publicOnly || Generator.isPublic($0) }.flatMap { token in
                (token.asProtocol?.inheritedTypes ?? (token as? ClassDeclaration)?.inheritedTypes ?? []).map { type in
                    String(type.prefix { $0 != "<" }).filter { !$0.isWhitespace }
                }
            }
        }
    }

    /// - Parameter singleFileOutput: whether the files are joined into one, which then needs one access level per import.
    static func generate(for module: Module, singleFileOutput: Bool, verbose: Bool) async throws -> [GeneratedFile] {
        let prepared = try await prepare(module)
        guard singleFileOutput else {
            return try await render(prepared, sharedImports: nil, verbose: verbose)
        }
        // A single file has every file's imports once, at its top, which the mocks tell.
        var files = try await render(prepared, sharedImports: "", verbose: verbose)
        guard let first = files.first else { return files }
        let imports = prepared.imports(for: prepared.files, mocks: files.map(\.contents).joinedByBlankLines())
        files[0] = GeneratedFile(path: first.path, contents: [imports, first.contents].joinedByBlankLines())
        return files
    }

    /// The mocks of a module whose sources belong to several Swift modules, as the build plugin writes them: each of
    /// `splitModules` gets a file of its own, which imports only that module's sources' imports and the entry's
    /// imports other than its other Swift modules, so a name means in the mocks what it means in the source. The
    /// files of the other modules, or of none the entry knows, share `rest`.
    /// - Returns: the contents of each of `splitModules`, empty for a module without mocks, and of the rest.
    static func generateSplit(for module: Module, splitModules: [String], verbose: Bool) async throws -> (rest: String, byModule: [String: String]) {
        let prepared = try await prepare(module)
        let split = Set(splitModules)
        func splitModule(of file: FileRepresentation) -> String? {
            prepared.swiftModules[file.file.path.standardRawValue].flatMap { split.contains($0) ? $0 : nil }
        }
        func contents(of files: [FileRepresentation]) async throws -> String {
            guard !files.isEmpty else { return "" }
            // Without shared imports, each file's come after its header; the mocks then tell which imports are public.
            let mocks = try await render(prepared, files: files, sharedImports: "", verbose: verbose).map(\.contents).joinedByBlankLines()
            return [prepared.imports(for: files, mocks: mocks), mocks].joinedByBlankLines()
        }
        var byModule: [String: String] = [:]
        for name in splitModules {
            byModule[name] = try await contents(of: prepared.files.filter { splitModule(of: $0) == name })
        }
        return (try await contents(of: prepared.files.filter { splitModule(of: $0) == nil }), byModule)
    }

    /// The mocks of several modules joined into one file, as the build plugins and a shared `output` write them. The
    /// imports of all the modules come once, at the top, each module in the strongest form any of them asks for.
    static func generateJoined(for modules: [Module], verbose: Bool) async throws -> String {
        var prepared: [PreparedModule] = []
        for module in modules {
            prepared.append(try await prepare(module))
        }
        var mocks: [String] = []
        for module in prepared {
            // The shared imports stand in for the module's own, so none are repeated.
            mocks += try await render(module, sharedImports: "", verbose: verbose).map(\.contents)
        }
        guard prepared.contains(where: { !$0.files.isEmpty }) else { return mocks.joinedByBlankLines() }
        let candidates = prepared.reduce(into: Set<String>()) { $0.formUnion($1.publicModules(in: $1.files)) }
        let sharedImports = FileHeaderHandler.imports(
            for: prepared.flatMap(\.files),
            imports: OrderedSet(prepared.flatMap(\.module.imports)).values,
            publicImports: OrderedSet(prepared.flatMap(\.module.publicImports)).values,
            testableImports: OrderedSet(prepared.flatMap(\.module.testableImports)).values,
            publicModules: usedPublicly(
                candidates,
                by: PublicNames(in: mocks.joinedByBlankLines()),
                moduleTypes: prepared.reduce(into: [:]) { types, module in
                    types.merge(module.moduleTypes) { existing, added in existing + added.filter { !existing.contains($0) } }
                },
                knownModules: knownModules(
                    complete: prepared.reduce(into: Set<String>()) { $0.formUnion($1.completeModules) },
                    entry: prepared.reduce(into: Set<String>()) { $0.formUnion($1.swiftModules.values) },
                    importedBy: prepared.flatMap(\.files)
                ),
                aliasedNames: prepared.reduce(into: [:]) { aliases, module in aliases.merge(module.aliasedNames) { $0.union($1) } },
                memberTypealiases: memberTypealiases(in: prepared.flatMap(\.files)),
                ownModule: nil
            ),
            typesByModule: prepared.reduce(into: [String: [TopLevelType]]()) { typesByModule, module in
                typesByModule.merge(module.typesByModule) { existing, added in existing + added.filter { !existing.contains($0) } }
            }
        )
        let contents = [sharedImports] + mocks
        return contents.joinedByBlankLines()
    }

    /// Each of the module's sources with the files it stands for, a glob's matches, and a warning for each source that
    /// matches none: usually a typo or a moved directory, which would otherwise just leave mocks out. The files a build
    /// plugin passes are used as they are, and aren't checked.
    static func expandSources(of module: Module) -> (sources: [(source: Path, files: [Path])], warnings: [String]) {
        let expanded = (module.sources ?? []).map { source in
            (source: source, files: module.sourcesAreFromPlugin ? [source].filter(\.exists) : Glob(pattern: source.description).paths.map { Path($0) })
        }
        var warnings = module.sourcesAreFromPlugin ? [] : expanded.filter(\.files.isEmpty).map { source, _ in
            // As written, without the escapes the Cuckoofile's folder got when the source was joined to it.
            "The source '\(Glob.unescaped(source.rawValue))' of module \(module.name) matches no files."
        }
        // Run by hand, an entry has only its own `sources`: without any it generates an empty file.
        if !module.sourcesAreFromPlugin, module.sources?.isEmpty ?? true {
            warnings.append("Module \(module.name) lists no sources, so it generates no mocks. List the files to mock in its `sources`, as `sources = [\"Sources/App/**/*.swift\"]`.")
        }
        return (expanded, warnings)
    }

    /// The plugin's declaration files, with a module the `sources` table names for one of its files in place of the
    /// name the plugin gave it. In an Xcode project the plugin can only guess a target's module from its product's
    /// name, which `PRODUCT_MODULE_NAME` can change: a file the table lists under `Payments` puts all of its target's
    /// files, guessed as `Payments_Feature`, in `Payments`. A guess that is itself one of the table's modules is kept.
    static func declarationSources(_ sources: [Module.PluginSource], namedBy swiftModules: [String: String]) -> [Module.PluginSource] {
        let tableModules = Set(swiftModules.values)
        var renamed: [String: String] = [:]
        for source in sources {
            guard let guessed = source.swiftModule, !tableModules.contains(guessed), renamed[guessed] == nil,
                  let named = swiftModules[source.path.standardRawValue] else { continue }
            renamed[guessed] = named
        }
        guard !renamed.isEmpty else { return sources }
        return sources.map { source in
            guard let named = source.swiftModule.flatMap({ renamed[$0] }) else { return source }
            return Module.PluginSource(path: source.path, swiftModule: named)
        }
    }

    private static func prepare(_ module: Module) async throws -> PreparedModule {
        let (expandedSources, warnings) = expandSources(of: module)
        for warning in warnings {
            printToStandardError("warning: cuckoo: \(warning)\n")
        }
        let sortedInputPathValues = Set(expandedSources.flatMap(\.files).map { $0.standardRawValue }).sorted()
        // The Swift module of each input file, where it's known: from the table form of `sources`, where a file
        // that two modules' globs match stays with the first, or for the files in its directory, from the plugin.
        let swiftModules = Dictionary(
            expandedSources.flatMap { source, files in
                files.compactMap { path in
                    (module.swiftModules[source] ?? module.sourceModule.flatMap { $0.contains(path) ? $0.name : nil })
                        .map { (path.standardRawValue, $0) }
                }
            }
        ) { first, _ in first }

        // Each file is read once, for the names it declares and then for its mocks. One that can't be read fails the
        // module, which would otherwise miss its mocks without a word.
        let inputFiles = try await sortedInputPathValues
            .map { Path($0) }
            .filter { $0.exists }
            .map(TextFile.init(path:))
            .concurrentMap { file -> (file: TextFile, source: String) in
                do {
                    return (file, try String(contentsOf: file.path.url, encoding: .utf8))
                } catch {
                    throw GeneratorError.unreadableSource(file.path.rawValue, error: error)
                }
            }

        // An attribute isolates a declaration only if it names a global actor, and an argument is recorded as a
        // placeholder if its type is `~Copyable`. Either may be declared in another file.
        let scannedFiles = await inputFiles.concurrentMap { file, source -> (names: Crawler.DeclaredNames, swiftModule: String?, types: [TopLevelType], values: Crawler.ValueDefaults) in
            let swiftModule = swiftModules[file.path.standardRawValue]
            return (Crawler.declaredNames(in: source), swiftModule, swiftModule.map { _ in Crawler.topLevelTypes(in: source) } ?? [], Crawler.valueDefaults(in: source))
        }
        let declaredNames = scannedFiles.reduce(into: Crawler.DeclaredNames()) { $0.formUnion($1.names) }
        // Every type the sources of a known module declare, which the generated files import by name.
        let typesByModule = scannedFiles.reduce(into: [String: [TopLevelType]]()) { typesByModule, file in
            guard let swiftModule = file.swiftModule else { return }
            typesByModule[swiftModule, default: []] += file.types
        }

        let crawled = await inputFiles.concurrentMap { file, source -> (file: FileRepresentation, unmockedProtocols: Set<String>) in
            log(.verbose, message: "Processing file: \(file.path)")
            let crawler = Crawler.crawl(
                source: source,
                url: file.path.url,
                globalActors: declaredNames.globalActors.union(module.globalActors),
                noncopyableTypes: declaredNames.unconditionallyNoncopyableTypes,
                conditionallyCopyableTypes: declaredNames.conditionallyCopyableTypes,
                closureTypealiases: declaredNames.closureTypealiasesThroughAliases,
                nonPublicTypes: declaredNames.nonPublicTypes,
                genericTypes: declaredNames.genericTypes,
                qualifiedGenericTypes: declaredNames.qualifiedGenericTypes,
                uncheckedSendableTypes: declaredNames.uncheckedSendableTypes,
                protocolsAndClasses: declaredNames.protocolsAndClasses,
                compositionTypealiases: declaredNames.compositionTypealiases,
                actors: declaredNames.actors,
                privateNames: declaredNames.privateNames,
                nominalTypes: declaredNames.nominalTypes,
                capitalizedFunctions: declaredNames.capitalizedFunctions,
                defaultIsolation: module.options.defaultIsolation
            )
            for diagnostic in crawler.diagnostics {
                printToStandardError("\(diagnostic)\n")
            }
            log(.verbose, message: "Successfully processed file: \(file.path)")
            return (FileRepresentation(file: file, imports: crawler.imports, tokens: crawler.tokens), crawler.unmockedProtocols)
        }
        // Every type of the entry's modules, also in files it doesn't list, and the same names in the modules they
        // import, which the build plugin passes the files of: a module's own type hides an import's of its name.
        let entryModules = Set(swiftModules.values)
        let listedPaths = Set(sortedInputPathValues)
        let declarationSources = declarationSources(module.declarationSources, namedBy: swiftModules)
        let ownTypes = await declarationSources
            .filter { source in source.swiftModule.map(entryModules.contains) == true && !listedPaths.contains(source.path.standardRawValue) }
            .concurrentMap { source -> (module: String, types: [TopLevelType]) in
                (source.swiftModule ?? "", (try? String(contentsOf: source.path.url, encoding: .utf8)).map(Crawler.topLevelTypes(in:)) ?? [])
            }
            .reduce(into: typesByModule) { types, file in types[file.module, default: []] += file.types }
        let ownNames = Set(ownTypes.filter { entryModules.contains($0.key) }.values.flatMap { $0.map(\.name) })
        let importedModules = Set(crawled.flatMap { $0.file.imports.map(\.module) } + module.testableImports + module.imports + module.publicImports)
            .subtracting(entryModules)
        // Most files of an imported module declare none of the names, which a look at their words tells without
        // parsing them.
        let moduleTypes = await declarationSources
            .filter { source in source.swiftModule.map(importedModules.contains) == true }
            .concurrentMap { source -> (module: String, types: [TopLevelType]) in
                guard let text = try? String(contentsOf: source.path.url, encoding: .utf8), mayDeclare(ownNames, in: text) else {
                    return (source.swiftModule ?? "", [])
                }
                return (source.swiftModule ?? "", Crawler.topLevelTypes(in: text).filter { ownNames.contains($0.name) })
            }
            .reduce(into: ownTypes) { types, file in types[file.module, default: []] += file.types }
        let flatMappedFiles = withoutDescendants(
            of: crawled.reduce(into: Set<String>()) { $0.formUnion($1.unmockedProtocols) },
            in: crawled.map { $0.file.flatMappingMemberContainers() }
        )
        for warning in duplicateDeclarationWarnings(flatMappedFiles) {
            printToStandardError("warning: cuckoo: \(warning)\n")
        }
        // What a type inherits from another module names that module's types as the type's module reads them.
        let qualification = ModuleQualification(files: flatMappedFiles, swiftModules: swiftModules, moduleTypes: moduleTypes, nominalTypes: declaredNames.nominalTypes)
        for warning in qualification.warnings {
            printToStandardError("warning: cuckoo: \(warning)\n")
        }
        let inheritedFiles = mergingAndBinding(flatMappedFiles, defaultIsolation: module.options.defaultIsolation, typealiases: declaredNames.typealiases, types: declaredNames.publicTypes.union(declaredNames.nonPublicTypes), nominalTypes: declaredNames.nominalTypes, sourceModules: Set(swiftModules.values), qualification: qualification)
        let finalFiles = inheritedFiles.map { file in file.replacing(tokens: file.tokens.map { $0.resolvingSelf() }) }

        let selection = try TypeSelection(
            protocolsOnly: module.options.protocolsOnly,
            patterns: module.regexes,
            exclude: module.exclude,
            spansModules: Set(swiftModules.values).count > 1
        )
        let parsedFiles = selection.selecting(in: finalFiles, modules: swiftModules)
        for warning in selection.unmatchedWarnings(in: finalFiles, declaredTypes: declaredNames.nominalTypes, modules: swiftModules, entry: module.name) {
            printToStandardError("warning: cuckoo: \(warning)\n")
        }
        let declaredTypes = declaredNames.nominalTypes.union(declaredNames.typealiases.keys).union(declaredNames.closureTypealiases.keys)
        let allTokens = finalFiles.flatMap(\.tokens)
        // Declared under `#if`: their typealiases go under the same conditions.
        let conditionalTypes = Dictionary(allTokens.compactMap { token -> (String, [String])? in
            guard let named = token as? any HasName & HasEnclosingCompilationConditions, !named.enclosingCompilationConditions.isEmpty else { return nil }
            return (named.fullyQualifiedName, named.enclosingCompilationConditions)
        }) { first, _ in first }
        let containers = Dictionary(allTokens.compactMap { token in (token as? any ContainerToken).map { ($0.fullyQualifiedName, $0) } }) { first, _ in first }
        let mockableFiles = parsedFiles.map { file in
            file.replacing(tokens: file.tokens.filter { $0.isMockable }.map { token in
                withOuterScopeTypealiases(token, declaredTypes: declaredTypes, conditionalTypes: conditionalTypes, genericTypes: declaredNames.qualifiedGenericTypes, containers: containers)
            })
        }
        // Only for the classes the settings keep.
        for case let classToken as ClassDeclaration in mockableFiles.flatMap(\.tokens) {
            guard let superclass = classToken.unmockedGenericSuperclass else { continue }
            printToStandardError("warning: cuckoo: '\(classToken.fullyQualifiedName)' inherits from the generic class '\(superclass.name)', so its mock doesn't override what it inherits, which runs the real implementation: \(superclass.members.map { "'\($0)'" }.joined(separator: ", ")).\n")
        }
        let defaults = GeneratedDefaults(
            files: mockableFiles,
            names: TypeNames(typealiases: declaredNames.typealiases, types: declaredNames.publicTypes.union(declaredNames.nonPublicTypes), files: mockableFiles),
            declaredTypes: declaredNames.nominalTypes.union(declaredNames.typealiases.keys),
            moduleNames: Set(swiftModules.values).union([module.name]),
            genericTypes: declaredNames.qualifiedGenericTypes,
            fileValues: scannedFiles.map { file in (file.values, file.swiftModule.map(module.testableImports.contains)) },
            defaultIsolation: module.options.defaultIsolation
        )
        let declaringPaths = flatMappedFiles.reduce(into: [String: [String]]()) { paths, file in
            for token in file.tokens where token.asProtocol != nil || token is ClassDeclaration {
                guard let named = token as? any HasName else { continue }
                paths[named.fullyQualifiedName, default: []].append(file.file.path.standardRawValue)
            }
        }
        let publicTypealiasFiles = Set(crawled.filter { $0.file.tokens.contains { ($0 as? Typealias)?.isPublic == true } }.map(\.file.file.path.standardRawValue))
        return PreparedModule(
            module: module,
            files: mockableFiles,
            typesByModule: typesByModule,
            moduleTypes: moduleTypes,
            defaults: defaults,
            publicTypealiasFiles: publicTypealiasFiles,
            swiftModules: swiftModules,
            sourceFiles: Dictionary(flatMappedFiles.map { ($0.file.path.standardRawValue, $0) }) { first, _ in first },
            declaringPaths: declaringPaths,
            completeModules: Set(declarationSources.compactMap(\.swiftModule)).intersection(entryModules),
            aliasedNames: aliasedNames(in: flatMappedFiles, moduleTypes: moduleTypes)
        )
    }

    /// Whether `source` may declare a type named one of `names`: a declaration keyword followed by the name.
    private static func mayDeclare(_ names: Set<String>, in source: String) -> Bool {
        guard !names.isEmpty else { return false }
        let keywords: Set<Substring> = ["struct", "class", "enum", "protocol", "actor", "typealias"]
        var previous: Substring = ""
        for word in source.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }) {
            if keywords.contains(previous), names.contains(String(word)) {
                return true
            }
            previous = word
        }
        return false
    }

    /// The container with a typealias for each type its parent's enclosing scopes declare, `Model = Feature.Model`
    /// for a type nested in `Feature.Screen`: its mock is declared in `extension Feature.Screen`, where
    /// Swift finds `Screen`'s members but not `Feature`'s. A name a nearer scope or the type itself declares hides
    /// an outer one, as it does in the source; a generic scope's types can't be named without its arguments.
    /// - Parameters:
    ///   - conditionalTypes: the `#if` conditions of the types declared under one, which their typealiases repeat.
    ///   - containers: the sources' classes and protocols by qualified name, whose nested names a type inherits.
    private static func withOuterScopeTypealiases(_ token: any Token, declaredTypes: Set<String>, conditionalTypes: [String: [String]], genericTypes: Set<String>, containers: [String: any ContainerToken]) -> any Token {
        guard let container = token as? any ContainerToken, let parent = container.parent?.value as? any HasName else { return token }
        let scopes = parent.fullyQualifiedName.split(separator: ".").map(String.init)
        guard scopes.count > 1 else { return token }
        // The names visible without a typealias: the type's own members and generic parameters, and the parent's.
        func names(in scope: String) -> Set<String> {
            Set(declaredTypes.compactMap { name in
                guard name.hasPrefix(scope + "."), !name.dropFirst(scope.count + 1).contains(".") else { return nil }
                return String(name.dropFirst(scope.count + 1))
            })
        }
        // Only the names the members use.
        let used = container.members.map { member -> String in
            switch member {
            case let method as Method: method.signature.description
            case let initializer as Initializer: initializer.signature.description
            case let variable as Variable: variable.type.description
            case let subscriptDeclaration as Subscript: subscriptDeclaration.signature
            case let typealiasDeclaration as Typealias: typealiasDeclaration.description
            default: ""
            }
        }.joined(separator: " ") + " " + (container.inheritedTypes + container.genericRequirements).joined(separator: " ")
        // Used as a type: not as another type's member, `Other.Model`, nor as a label, `Model:`.
        func isUsed(_ name: String) -> Bool {
            used.matches(of: Regex { Anchor.wordBoundary; name; Anchor.wordBoundary }.wordBoundaryKind(.simple)).contains { match in
                let before = used[..<match.range.lowerBound].last
                let after = used[match.range.upperBound...].first
                return before != "." && after != ":"
            }
        }
        // The names the type sees from what it inherits: a superclass's or parent protocol's nested types and
        // typealiases, found from the scope it's declared in outwards, and theirs in turn.
        func inheritedNames(of type: any ContainerToken, depth: Int = 0) -> Set<String> {
            guard depth < 16 else { return [] }
            let scope = type.fullyQualifiedName.split(separator: ".").map(String.init).dropLast()
            return type.inheritedTypes.reduce(into: Set<String>()) { result, inherited in
                let name = String(inherited.prefix { $0 != "<" })
                let candidates = stride(from: scope.count, through: 0, by: -1).map { (scope.prefix($0) + [name]).joined(separator: ".") }
                guard let found = candidates.lazy.compactMap({ containers[$0] }).first else { return }
                result.formUnion(names(in: found.fullyQualifiedName))
                result.formUnion(found.members.compactMap { ($0 as? Typealias)?.alias })
                result.formUnion(inheritedNames(of: found, depth: depth + 1))
            }
        }
        var hidden = names(in: parent.fullyQualifiedName).union(names(in: container.fullyQualifiedName))
            .union(container.genericParameters.map(\.name)).union([container.name]).union(inheritedNames(of: container))
        var aliases: [OuterScopeTypealias] = []
        for length in stride(from: scopes.count - 1, through: 1, by: -1) {
            let scope = scopes.prefix(length).joined(separator: ".")
            let declared = names(in: scope)
            if !(1...length).contains(where: { genericTypes.contains(scopes.prefix($0).joined(separator: ".")) }) {
                aliases += declared.subtracting(hidden).filter(isUsed).sorted().map { name in
                    OuterScopeTypealias(declaration: "\(name) = \(scope).\(name)", conditions: conditionalTypes["\(scope).\(name)"] ?? [])
                }
            }
            hidden.formUnion(declared)
        }
        guard !aliases.isEmpty else { return token }
        switch container {
        case var classToken as ClassDeclaration:
            classToken.outerScopeTypealiases = aliases
            return classToken
        case var protocolToken as ProtocolDeclaration:
            protocolToken.outerScopeTypealiases = aliases
            return protocolToken
        default:
            return token
        }
    }

    /// - Parameter sharedImports: the imports of a single output file, which go at the top of its first file; without
    ///   them, every file has its own.
    /// - Parameter files: the files to render, by default all of the module's.
    private static func render(_ prepared: PreparedModule, files: [FileRepresentation]? = nil, sharedImports: String?, verbose: Bool) async throws -> [GeneratedFile] {
        let module = prepared.module
        let timestamp = verbose ? Date().description : nil
        let files = files ?? prepared.files
        let firstPath = files.first?.file.path
        return try await files.concurrentMap { file in
            let mocks = try mocks(of: file, module: module, defaults: prepared.defaults)
            return GeneratedFile(
                path: file.file.path,
                contents: [
                    file.file.path == firstPath && sharedImports?.isEmpty == false ? sharedImports : nil,
                    FileHeaderHandler.header(for: file, relativeTo: module.projectDirectory, timestamp: timestamp),
                    sharedImports == nil ? prepared.imports(for: [file], mocks: mocks ?? "") : nil,
                    mocks,
                ]
                .compactMap { $0 }
                .joinedByBlankLines()
            )
        }
    }

    /// The mocks of `file`'s types. A source file that isn't valid Swift, as one in the middle of an edit, can give
    /// mocks that don't parse either: then it's left out with a warning, and the module's other files are mocked.
    private static func mocks(of file: FileRepresentation, module: Module, defaults: GeneratedDefaults) throws -> String? {
        do {
            return try GeneratorHelper.generate(tokens: file.tokens, keepDocumentation: module.options.keepDocumentation, mockNaming: module.options.mockNaming, defaults: defaults, defaultIsolation: module.options.defaultIsolation)
        } catch {
            guard let source = try? file.file.read(), Parser.parse(source: source).hasError else { throw error }
            printToStandardError("\(file.file.path): warning: cuckoo: This file isn't valid Swift, so its types aren't mocked. The compiler reports what to fix.\n")
            return nil
        }
    }

    /// The names that the typealiases of `files`, top-level or members, and of `moduleTypes` stand for, by the
    /// typealias's name, where each is a named type (see ``TopLevelType/aliasedName``), and none for another.
    private static func aliasedNames(in files: [FileRepresentation], moduleTypes: [String: [TopLevelType]]) -> [String: Set<String>] {
        var aliases: [String: Set<String>] = [:]
        for type in moduleTypes.values.joined() {
            guard let aliased = type.aliasedName else { continue }
            aliases[type.name, default: []].insert(aliased)
        }
        func collect(_ token: any Token) {
            // A member typealias of another kind of type is still a name the sources declare.
            if let alias = token as? Typealias {
                var parser = Parser(alias.original)
                let aliased = Crawler.aliasedName(of: TypeSyntax.parse(from: &parser))
                aliases[String(alias.alias.prefix { $0 != "<" }), default: []].formUnion([aliased].compactMap { $0 })
            }
            (token as? any HasMembers)?.members.forEach(collect)
        }
        files.flatMap(\.tokens).forEach(collect)
        return aliases
    }

    /// The modules whose types the generator knows, as far as a public mock of `files` can name them: every type of
    /// a `complete` module, whose files the build plugin passes, and otherwise the listed ones of the `entry`'s
    /// modules, unless `files` import the module publicly, which tells that they may name its other types.
    private static func knownModules(complete: Set<String>, entry: Set<String>, importedBy files: [FileRepresentation]) -> Set<String> {
        complete.union(entry.subtracting(files.flatMap(\.imports).filter(\.isPublic).map(\.module)))
    }

    /// Of `candidates`, the modules that public declarations naming `names` use, so their imports must be public: a
    /// public import that no public declaration uses is a warning, and Swift counts a module as used once one of them
    /// names any of its declarations. A module is used where they name it or one of its types, also through a
    /// typealias of the type, and a Foundation module where they name one of the types ``FoundationNames`` lists.
    /// Where they name a type that no known module declares, as one of the SDK's, it may be any other module's: those
    /// stay public, and every module does where an expression names something unknown, which may be anything's.
    /// - Parameters:
    ///   - knownModules: the modules whose types the declarations can name only where `moduleTypes` has them.
    ///   - memberTypealiases: the member typealiases of the mocked types and their parents, which the mocks name as
    ///     they inherit them.
    ///   - ownModule: the module the mocked types belong to, whose types hide the same names of other modules.
    ///   - visibleModules: the modules the file imports, whose types its names can mean; all where nil.
    static func usedPublicly(
        _ candidates: Set<String>,
        by names: PublicNames,
        moduleTypes: [String: [TopLevelType]],
        knownModules: Set<String>,
        aliasedNames: [String: Set<String>],
        memberTypealiases: Set<String> = [],
        ownModule: String?,
        visibleModules: Set<String>? = nil
    ) -> Set<String> {
        guard names.hasPublicDeclarations else { return [] }
        // A typealias of a named type uses that type, whose module Swift requires a public import of.
        var types = names.types
        var pending = Array(names.types.union(names.values))
        while let name = pending.popLast() {
            for aliased in aliasedNames[name] ?? [] where types.insert(aliased).inserted {
                pending.append(aliased)
            }
        }
        let used = types.union(names.values)
        let ownNames = Set((ownModule.flatMap { moduleTypes[$0] } ?? []).map(\.name))
        // A type of a module the file doesn't import isn't what a name means there, which may be an SDK type's.
        let knownNames = moduleTypes.filter { visibleModules?.contains($0.key) ?? true }.values
            .reduce(into: Set<String>()) { $0.formUnion($1.map(\.name)) }
        // A Foundation module's own types are its, unless one of the entry's modules declares the name.
        let foundationNames = candidates.reduce(into: [String: Set<String>]()) { result, module in
            result[module] = FoundationNames.byModule[module]?.subtracting(knownNames)
        }
        // A member typealias of a mocked type or its parent, which the mock names as it inherits it, is the sources'.
        let explained = knownNames.union(moduleTypes.keys).union(candidates).union(names.declared).union(StandardLibrary.names)
            .union(foundationNames.values.joined()).union(memberTypealiases)
        let unexplainedValue = !names.values.subtracting(explained).isEmpty
        let unexplainedType = !types.subtracting(explained).isEmpty
        return candidates.filter { module in
            let moduleNames = Set((moduleTypes[module] ?? []).map(\.name)).union(foundationNames[module] ?? [])
            let named = used.contains(module) || !used.isDisjoint(with: module == ownModule ? moduleNames : moduleNames.subtracting(ownNames))
            return named || unexplainedValue || (unexplainedType && !knownModules.contains(module))
        }
    }

    /// The modules a public mock's declaration can name: Cuckoo, the modules of the mocked types, which are the
    /// `sourceModules` and the testable imports, whichever import list names them, and whatever the files declaring
    /// a public mocked type or a public typealias, which a public mock may name or expand, import publicly. Under
    /// `InternalImportsByDefault`, a plain import is internal and a public mock can't use its types. Every other import
    /// stays plain, because a public import that no public declaration uses is a warning: in a joined output, the
    /// other files don't make their public imports public.
    /// ``usedPublicly(_:by:moduleTypes:knownModules:aliasedNames:memberTypealiases:ownModule:visibleModules:)`` then keeps the ones
    /// the mocks use.
    fileprivate static func publicModules(
        in files: [FileRepresentation],
        module: Module,
        sourceModules: Set<String>,
        publicTypealiasFiles: Set<String>
    ) -> Set<String> {
        func declaresPublicMock(_ file: FileRepresentation) -> Bool {
            file.tokens.contains(where: isPublic)
        }
        guard files.contains(where: declaresPublicMock) else { return [] }
        let publicFiles = files.filter { declaresPublicMock($0) || publicTypealiasFiles.contains($0.file.path.standardRawValue) }
        return Set(["Cuckoo"] + module.testableImports + publicFiles.flatMap { $0.imports.filter(\.isPublic).map(\.module) })
            .union(sourceModules)
    }

    /// The names of the member typealiases that the top-level types of `files` declare.
    fileprivate static func memberTypealiases(in files: [FileRepresentation]) -> Set<String> {
        Set(files.flatMap(\.tokens).flatMap { ($0 as? any HasMembers)?.members ?? [] }.compactMap { member in
            (member as? Typealias).map { String($0.alias.prefix { $0 != "<" }) }
        })
    }

    /// Whether `token` is a public or open declaration.
    fileprivate static func isPublic(_ token: any Token) -> Bool {
        guard let token = token as? any HasAccessibility else { return false }
        return token.accessibility == .public || token.accessibility == .open
    }

    /// The files without the protocols that refine an unmocked one, directly or through others: their mocks would
    /// have to implement the requirement that left it out. Each gets a warning naming the protocol it refines.
    /// - Parameter unmocked: the unmocked protocols' qualified names.
    private static func withoutDescendants(of unmocked: Set<String>, in files: [FileRepresentation]) -> [FileRepresentation] {
        var unmocked = unmocked
        let protocols = files.flatMap(\.tokens).compactMap { $0 as? ProtocolDeclaration }
        let declared = Set(files.flatMap(\.tokens).compactMap { ($0 as? any Token & HasName)?.fullyQualifiedName }).union(unmocked)
        // The qualified name a parent written in `child` refers to: the innermost enclosing scope that declares it.
        func qualifiedName(of parent: String, in child: ProtocolDeclaration) -> String? {
            var scopes = child.fullyQualifiedName.split(separator: ".").map(String.init).dropLast()
            while true {
                let candidate = (scopes + [parent]).joined(separator: ".")
                if declared.contains(candidate) { return candidate }
                guard !scopes.isEmpty else { return nil }
                scopes.removeLast()
            }
        }
        var changed = !unmocked.isEmpty
        while changed {
            changed = false
            for protocolToken in protocols where !unmocked.contains(protocolToken.fullyQualifiedName) {
                guard let parent = protocolToken.inheritedTypes.map(\.withoutGenericArguments).first(where: { qualifiedName(of: $0, in: protocolToken).map(unmocked.contains) ?? false }) else { continue }
                unmocked.insert(protocolToken.fullyQualifiedName)
                changed = true
                printToStandardError("warning: cuckoo: '\(protocolToken.fullyQualifiedName)' isn't mocked: it refines '\(parent)', which isn't mocked.\n")
            }
        }
        return files.map { file in
            file.replacing(tokens: file.tokens.filter { ($0 as? ProtocolDeclaration).map { !unmocked.contains($0.fullyQualifiedName) } ?? true })
        }
    }

    /// Two protocols or classes with the same qualified name, neither under `#if`, get two mocks of the same name,
    /// which don't compile together. That happens when an entry's sources span modules or folders that each declare
    /// the type. The warning names the files, so the build's "invalid redeclaration" has an explanation.
    static func duplicateDeclarationWarnings(_ files: [FileRepresentation]) -> [String] {
        var firstFiles: [String: Path] = [:]
        var warnings: [String] = []
        for file in files {
            for token in file.tokens where token.isClass || token.isProtocol {
                guard let named = token as? any Token & HasName,
                      (token as? any HasAttributes)?.hasCompilationCondition != true,
                      (token as? any HasEnclosingCompilationConditions)?.enclosingCompilationConditions.isEmpty != false else { continue }
                if let first = firstFiles[named.fullyQualifiedName] {
                    warnings.append("'\(named.fullyQualifiedName)' is declared in \(first) and in \(file.file.path), so their mocks have the same name and don't compile together. List only one of them in the module's `sources`.")
                } else {
                    firstFiles[named.fullyQualifiedName] = file.file.path
                }
            }
        }
        return warnings
    }

    /// The files with each protocol and class merged with what it inherits, then each protocol bound to the class
    /// it requires, both resolved by scope as Swift does.
    private static func mergingAndBinding(_ files: [FileRepresentation], defaultIsolation: Isolation?, typealiases: [String: String], types: Set<String>, nominalTypes: Set<String>, sourceModules: Set<String>, qualification: ModuleQualification) -> [FileRepresentation] {
        var names = TypeNames(typealiases: typealiases, types: types, files: files, sourceModules: sourceModules)
        names.qualification = qualification
        let merged = Method.Signature.$declaredTypes.withValue(nominalTypes) {
            files.map { $0.mergingInheritance(with: files, names: names, defaultIsolation: defaultIsolation) }
        }
        return bindingSuperclasses(merged, names: TypeNames(typealiases: typealiases, types: types, files: merged, sourceModules: sourceModules), nominalTypes: nominalTypes)
    }

    /// Binds every protocol that requires a superclass to it: a class declared in the sources that the protocol
    /// names, as `protocol P: Base` or `where Self: Base`, directly or through another protocol, or `NSObject` for
    /// an `NSObjectProtocol`. The protocol's mock then subclasses it.
    /// A generic class's arguments are qualified from the scope of the protocol that wrote them: merging inheritance
    /// leaves each protocol's `inheritedTypes` as it declared them.
    private static func bindingSuperclasses(_ filesRepresentation: [FileRepresentation], names: TypeNames, nominalTypes: Set<String>) -> [FileRepresentation] {
        func superclass(of protocolDeclaration: ProtocolDeclaration, visited: Set<String>) -> (name: String, declaration: ClassDeclaration?)? {
            guard !visited.contains(protocolDeclaration.fullyQualifiedName) else { return nil }
            // A generic class is bound with the arguments it's written with, `: Gen<Int>`, and found by its name.
            let parents = protocolDeclaration.inheritedTypes.map { inheritedType in
                let name = inheritedType.firstIndex(of: "<").map { String(inheritedType[..<$0]) } ?? inheritedType
                let arguments = String(inheritedType.dropFirst(name.count))
                return (inheritedType, names.resolve(name, from: protocolDeclaration.fullyQualifiedName), arguments)
            }
            for (inheritedType, resolved, arguments) in parents {
                if inheritedType == "NSObjectProtocol" {
                    return ("NSObject", nil)
                }
                // Named by its qualified name, which reads the same from wherever the mock is: a parent protocol
                // may have named it relative to its own scope.
                if let declaration = resolved as? ClassDeclaration {
                    // Canonical, so `extension App.Outer` scopes to `Outer`.
                    let scope = names.canonical(protocolDeclaration.fullyQualifiedName).split(separator: ".").dropLast().map(String.init)
                    let typeNames = nominalTypes.union(names.typealiases.keys)
                    return (declaration.fullyQualifiedName + qualifying(arguments, in: scope, nominalTypes: typeNames), declaration)
                }
            }
            return parents.lazy
                .compactMap { $0.1 as? ProtocolDeclaration }
                .compactMap { superclass(of: $0, visited: visited.union([protocolDeclaration.fullyQualifiedName])) }
                .first
        }

        return filesRepresentation.map { file in
            file.replacing(tokens: file.tokens.map { token in
                guard let protocolDeclaration = token.asProtocol,
                      let superclass = superclass(of: protocolDeclaration, visited: []) else { return token }
                return protocolDeclaration.replacing(superclass: superclass.name, declaration: superclass.declaration)
            })
        }
    }

    /// Generic arguments, `<Item>`, written in `scope`, with each type or typealias they name from that scope written qualified,
    /// so they read the same in the mock: `<Item>` in `NS` is `<NS.Item>`.
    private static func qualifying(_ arguments: String, in scope: [String], nominalTypes: Set<String>) -> String {
        guard !arguments.isEmpty, !scope.isEmpty else { return arguments }
        final class Qualifier: SyntaxRewriter {
            let scope: [String]
            let nominalTypes: Set<String>
            init(scope: [String], nominalTypes: Set<String>) {
                self.scope = scope
                self.nominalTypes = nominalTypes
            }
            override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
                for length in stride(from: scope.count, through: 1, by: -1) {
                    let qualified = (scope.prefix(length) + [node.name.text]).joined(separator: ".")
                    if nominalTypes.contains(qualified) {
                        let arguments = node.genericArgumentClause.map { rewrite(Syntax($0)).trimmedDescription } ?? ""
                        var parser = Parser(qualified + arguments)
                        return TypeSyntax.parse(from: &parser)
                    }
                }
                return super.visit(node)
            }
        }
        // Parsed as the arguments of a placeholder type, which names nothing in the module.
        let placeholder = "__CuckooArguments"
        var parser = Parser(placeholder + arguments)
        let rewritten = Qualifier(scope: scope, nominalTypes: nominalTypes).rewrite(TypeSyntax.parse(from: &parser)).trimmedDescription
        return String(rewritten.dropFirst(placeholder.count))
    }

    enum GeneratorError: Error, CustomStringConvertible {
        case invalidRegex(String, error: any Error)
        case unreadableSource(String, error: any Error)

        var description: String {
            switch self {
            case .invalidRegex(let regex, let error):
                return "Invalid regular expression \"\(regex)\" because \(error)."
            case .unreadableSource(let path, let error):
                return "Failed to read the source file at '\(path)': \(error)"
            }
        }
    }
}

/// The classes and protocols an entry mocks, by its `protocolsOnly`, `regex` and `exclude` keys. `exclude` and
/// `regex` read a type by its qualified name within its module, as `Settings.Store`: an `exclude` entry names it
/// exactly, and a pattern matches any part of it. In an entry whose `sources` table spans several modules, an
/// `exclude` entry may also start with the module, as `App.Settings.Store`.
struct TypeSelection {
    let protocolsOnly: Bool
    let patterns: [(text: String, regex: Regex<AnyRegexOutput>)]
    let exclude: Set<String>
    let excludeOrder: [String]
    let spansModules: Bool

    init(protocolsOnly: Bool, patterns: [String], exclude: [String], spansModules: Bool) throws {
        self.protocolsOnly = protocolsOnly
        self.patterns = try patterns.map { pattern in
            do {
                return (pattern, try Regex(pattern).wordBoundaryKind(.simple))
            } catch {
                throw Generator.GeneratorError.invalidRegex(pattern, error: error)
            }
        }
        self.exclude = Set(exclude)
        self.excludeOrder = exclude
        self.spansModules = spansModules
    }

    /// The names an `exclude` entry can give `token`: its qualified name, and, where the entry spans modules, that
    /// name after its module's.
    private func names(of token: any ContainerToken, module: String?) -> [String] {
        let name = token.fullyQualifiedName
        return spansModules ? [name] + (module.map { ["\($0).\(name)"] } ?? []) : [name]
    }

    private func matchesPatterns(_ token: any ContainerToken) -> Bool {
        patterns.isEmpty || patterns.contains { token.fullyQualifiedName.contains($0.regex) }
    }

    private func keeps(_ token: any Token, module: String?) -> Bool {
        guard let container = token as? any ContainerToken, token.isClass || token.isProtocol else { return true }
        if protocolsOnly, token.isClass { return false }
        return matchesPatterns(container) && !names(of: container, module: module).contains(where: exclude.contains)
    }

    /// The files with only the classes and protocols the entry mocks; a file left with none is dropped.
    func selecting(in files: [FileRepresentation], modules: [String: String]) -> [FileRepresentation] {
        files.compactMap { file in
            let module = modules[file.file.path.standardRawValue]
            let tokens = file.tokens.filter { keeps($0, module: module) }
            return tokens.isEmpty ? nil : file.replacing(tokens: tokens)
        }
    }

    /// A warning for each `exclude` entry and `regex` pattern that names no type of the sources. Every type the
    /// sources declare counts, by qualified name, also one Cuckoo doesn't mock, such as a private or `final` one,
    /// or a protocol it can't mock: excluding it changes nothing, but isn't a mistake.
    func unmatchedWarnings(in files: [FileRepresentation], declaredTypes: Set<String>, modules: [String: String], entry: String) -> [String] {
        let containers = files.flatMap { file in
            file.tokens.compactMap { token -> (container: any ContainerToken, module: String?)? in
                guard let container = token as? any ContainerToken, token.isClass || token.isProtocol else { return nil }
                return (container, modules[file.file.path.standardRawValue])
            }
        }
        let moduleNames = Set(modules.values)
        let prefixedDeclarations = spansModules ? moduleNames.flatMap { module in declaredTypes.map { "\(module).\($0)" } } : []
        let names = Set(containers.flatMap { self.names(of: $0.container, module: $0.module) })
            .union(declaredTypes)
            .union(prefixedDeclarations)
        let excludeWarnings = excludeOrder.filter { !names.contains($0) }.map { name in
            "The entry '\(entry)' excludes '\(name)', which names no type of its sources. Write a type's "
                + "name as its module qualifies it, as 'Settings.Store' for a nested type."
        }
        let qualifiedNames = declaredTypes.union(containers.map { $0.container.fullyQualifiedName })
        let patternWarnings = patterns.filter { pattern in
            !qualifiedNames.contains { $0.contains(pattern.regex) }
        }.map { pattern in
            "The entry '\(entry)' has the regex '\(pattern.text)', which matches no type of its sources. "
                + "A pattern matches a type's name as its module qualifies it, as 'Settings.Store'."
        }
        return excludeWarnings + patternWarnings
    }
}
