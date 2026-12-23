struct FileHeaderHandler {
    /// The comment that names the mocked file, by its path from `directory`, the Cuckoofile's folder, so it reads
    /// the same wherever the generator runs.
    static func header(for file: FileRepresentation, relativeTo directory: Path, timestamp: String?) -> String {
        let path = relativePath(of: file.file.path, from: directory)
        return [
            "// MARK: - Mocks generated from file: '\(path)'",
            timestamp.map { "at \($0)" },
        ]
        .compactMap { $0 }
        .joined(separator: " ")
    }

    /// The imports of the mocks of `files`, each once: one file's, or every file's when they're joined into one.
    /// - Parameters:
    ///   - sourceImports: what the sources import, by default what `files` do.
    ///   - ownModule: the module `files` belong to, whose types are imported by name in place of the same names
    ///     from other modules, as its own declarations hide them in its source.
    static func imports(
        for files: [FileRepresentation],
        sourceImports: [Import]? = nil,
        imports: [String],
        testableImports: [String],
        typesByModule: [String: [TopLevelType]] = [:],
        ownModule: String? = nil
    ) -> String {
        // `@_spi` groups per module: what the sources import, and for the mocked modules, every group the mocked
        // declarations use, because a testable import doesn't make SPI visible.
        var spiGroups: [String: [String]] = [:]
        func add(_ groups: [String], to module: String) {
            for group in groups where !spiGroups[module, default: []].contains(group) {
                spiGroups[module, default: []].append(group)
            }
        }
        // The own module's types hide the same names of other modules, also a source's import of one by name.
        let ownNames = Set(ownModule.map { typesByModule[$0] ?? [] }?.map(\.name) ?? [])
        let sourceImports = (sourceImports ?? files.flatMap(\.imports)).filter { sourceImport in
            guard case .component(_, let name) = sourceImport.target, sourceImport.module != ownModule else { return true }
            return !ownNames.contains(String(name.split(separator: ".").last ?? ""))
        }
        for sourceImport in sourceImports {
            add(sourceImport.spiGroups, to: sourceImport.description)
        }
        // The mocks repeat no `@_spi`, so the modules whose declarations they mock import every group those use: the
        // testable imports, and the sources' modules imported plainly.
        let declaredGroups = declaredSPIGroups(in: files.flatMap(\.tokens))
        let sourceModules = Set(typesByModule.keys).union(ownModule.map { [$0] } ?? [])
        let plainSourceModules = (imports + sourceImports.map(\.description)).filter(sourceModules.contains)
        for module in testableImports + plainSourceModules where module != "Cuckoo" {
            add(declaredGroups, to: module)
        }
        func spi(_ module: String) -> String {
            spiGroups[module, default: []].map { "@_spi(\($0)) " }.joined()
        }
        // A module imports once, testable where asked for. The mocks are internal, so no import is public: a source's
        // `public import` is plain in them.
        let unconditionalImports = OrderedSet(
            ["Cuckoo"] + sourceImports.filter { $0.compilationConditions.isEmpty }.map(\.description) + imports
        ).values
        .filter { !testableImports.contains($0) }
        // An import inside `#if` keeps its condition, so the mocks build wherever the source does. Imports under the
        // same condition share one block.
        var importsByCondition: [(condition: String, imports: OrderedSet<String>)] = []
        for sourceImport in sourceImports where !sourceImport.compilationConditions.isEmpty {
            let module = sourceImport.description
            guard !unconditionalImports.contains(module) && !testableImports.contains(module) else { continue }
            let condition = sourceImport.compilationConditions.joined(separator: " && ")
            let line = "\(spi(module))import \(module)"
            if let index = importsByCondition.firstIndex(where: { $0.condition == condition }) {
                importsByCondition[index].imports.insert(line)
            } else {
                importsByCondition.append((condition, OrderedSet([line])))
            }
        }
        let conditionalImports = importsByCondition.map { condition, imports in
            (["#if \(condition)"] + imports.values + ["#endif"]).joined(separator: "\n")
        }
        // A scoped import of each type the module declares beats every whole-module import, so the type's name
        // means it in the mocks even where another imported module declares the same name. Without a testable
        // import, only the public types are visible, and the `package` ones to mocks in the same package.
        let scopedImports = (testableImports + unconditionalImports).flatMap { module -> [String] in
            let testable = testableImports.contains(module)
            // An SPI type's import names its groups: the module's import has only those the mocked declarations use.
            let prefix = testable ? "@testable " : ""
            return (typesByModule[module] ?? [])
                .filter { testable || $0.accessibility >= .package }
                .filter { module == ownModule || !ownNames.contains($0.name) }
                .map { type in
                    let line = type.spiGroups.map { "@_spi(\($0)) " }.joined() + "\(prefix)import \(type.kind) \(module).\(type.name)"
                    guard !type.compilationConditions.isEmpty else { return line }
                    return "#if \(type.compilationConditions.joined(separator: " && "))\n\(line)\n#endif"
                }
        }
        return [
            unconditionalImports.map { "\(spi($0))import \($0)" },
            conditionalImports,
            testableImports.map { "\(spi($0))@testable import \($0)" },
            scopedImports,
        ]
        .flatMap { $0 }
        .joined(separator: "\n")
    }

    /// The `@_spi` groups of the declarations in `tokens` and of their members, in order of appearance.
    private static func declaredSPIGroups(in tokens: [any Token]) -> [String] {
        var groups: [String] = []
        func collect(_ token: any Token) {
            for group in ((token as? any HasAttributes)?.attributes ?? []).compactMap(\.spiGroup) where !groups.contains(group) {
                groups.append(group)
            }
            (token as? any HasMembers)?.members.forEach(collect)
        }
        tokens.forEach(collect)
        return groups
    }

    static func relativePath(of file: Path, from directory: Path) -> String {
        let path = file.absolute
        let directory = directory.absolute
        let base = path.commonAncestor(directory)
        let components = path.components.suffix(from: base.components.endIndex)
        let result = components.map { $0.rawValue }.joined(separator: Path.separator)
        let difference = directory.components.endIndex - base.components.endIndex
        return (0..<difference).reduce(result) { acc, _ in ".." + Path.separator + acc }
    }
}
