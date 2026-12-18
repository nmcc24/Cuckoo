import Foundation
import PackagePlugin

@main
struct CuckooPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let dependencyModules = target.dependencies
            .flatMap { dependency in
                switch dependency {
                case .product(let product):
                    return product.targets
                case .target(let target):
                    return [target]
                @unknown default:
                    return []
                }
            }
            // Only Swift targets: a C, C++ or Objective-C target's files aren't Swift for the generator to read.
            .compactMap { $0 as? SwiftSourceModuleTarget }
            .filter { isMockable($0.kind) && $0.moduleName != "Cuckoo" }
        // Each dependency's entry is named after its target, as the test target's own entry is.
        let sourceModules = dependencyModules.map { module in
            SourceModule(
                name: module.name,
                sources: module.sourceFiles.filter { $0.type == .source }.map(\.url),
                swiftModule: (module.moduleName, module.directoryURL)
            )
        }

        // Also a build command keyed by the target's own name, as in an Xcode project, so the Cuckoofile can have a
        // `[modules.TargetName]` entry that mocks files of the package's own dependencies, or lists its own
        // `sources`. Another package's products aren't passed to it: an entry lists their files to mock them. The
        // command still depends on every dependency's files, which a `sources` entry may name.
        let rootTargets = Set(context.package.targets.map(\.id))
        let ownModules = zip(dependencyModules, sourceModules).filter { rootTargets.contains($0.0.id) }.map(\.1)
        let selfModule = SourceModule(
            name: target.name,
            sources: sourceModules.flatMap(\.sources),
            listedSources: ownModules.flatMap(\.listedSources)
        )
        let configuration = try readCuckoofile(in: context.package.directoryURL)
        // An entry for none of them generates nothing, without an error: usually a misspelled or renamed module.
        let entries = cuckoofileModuleNames(in: configuration)
        let generated = Set(sourceModules.map(\.name) + [target.name])
        // A target itself can have an entry, and so can a module that a target compiling mocks, which depends on
        // Cuckoo, depends on directly: the plugin generates only for the direct dependencies of its target.
        let usableNames = usableEntryNames(of: context.package.targets.map { packageTarget in
            ScannedTarget(
                name: packageTarget.name,
                dependsOnCuckoo: dependsOnCuckoo(packageTarget.dependencies),
                dependencies: targetNames(of: packageTarget.dependencies)
            )
        })
        // The targets whose module is named otherwise, by module name, for an entry still named after the module: the
        // package's own, and those of the packages they depend on, whose products' targets can have entries.
        let reachableTargets = context.package.targets + context.package.targets.flatMap(\.recursiveTargetDependencies)
        let modulesTargets = Dictionary(reachableTargets.compactMap { packageTarget in
            (packageTarget as? SourceModuleTarget).flatMap { $0.moduleName == packageTarget.name ? nil : ($0.moduleName, packageTarget.name) }
        }) { first, _ in first }
        if let warning = unusedCuckoofileEntriesWarning(entries: entries, usableNames: usableNames.union(generated), modulesTargets: modulesTargets) {
            Diagnostics.warning(warning)
        }
        if !entries.isEmpty, entries.isDisjoint(with: generated) {
            Diagnostics.warning(
                "The Cuckoofile has no entry for target '\(target.name)' or its dependencies (\(generated.sorted().joined(separator: ", "))), "
                    + "so it gets no mocks. Its entries: \(entries.sorted().joined(separator: ", ")). Name an entry after one of them."
            )
        }
        // The entry named after the target mocks its own package's targets, or the files it lists: with neither, it
        // would generate an empty file.
        if entries.contains(target.name), ownModules.isEmpty, !cuckoofileEntry(named: target.name, listsSourcesIn: configuration) {
            Diagnostics.warning(
                "The Cuckoofile entry '\(target.name)' has no `sources`, and the target depends on no target of this package, "
                    + "so the entry mocks nothing. List the files to mock in its `sources`, as for another package's products."
            )
        }

        return try commandsPerModule(
            sourceModules: sourceModules + [selfModule],
            declarationSources: declarationSources(of: target.recursiveTargetDependencies),
            executableFactory: context.tool(named:),
            targetName: target.name,
            projectDir: context.package.directoryURL,
            configuration: configuration,
            derivedSourcesDir: context.pluginWorkDirectoryURL,
            projectSources: reachableSources(of: target, in: context.package)
        )
    }
}

/// The Swift files of `targets`, each with its module, which the generator reads for the names of the types they
/// declare.
private func declarationSources(of targets: [Target]) -> [ListedSource] {
    var seen: Set<String> = []
    return targets
        .compactMap { $0 as? SwiftSourceModuleTarget }
        .filter { seen.insert($0.moduleName).inserted }
        .flatMap { module in
            module.sourceFiles.filter { $0.type == .source }.map { ListedSource(swiftModule: module.moduleName, url: $0.url) }
        }
}

/// The Swift files of the package's own targets that `target`'s mocks can use: its own and those of the targets it
/// depends on, directly or not. An entry's `sources` may name any file, but a mock of a type in a module the test
/// target can't import doesn't compile, so the package's other targets, its other test targets among them, aren't
/// inputs of the target's commands.
private func reachableSources(of target: Target, in package: Package) -> [URL] {
    let reachable = Set([target.id] + target.recursiveTargetDependencies.map(\.id))
    return package.targets
        .filter { reachable.contains($0.id) }
        .compactMap { $0 as? SwiftSourceModuleTarget }
        .flatMap { $0.sourceFiles.filter { $0.type == .source }.map(\.url) }
}

/// Whether a target depends on Cuckoo, as one that compiles mocks does.
private func dependsOnCuckoo(_ dependencies: [TargetDependency]) -> Bool {
    dependencies.contains { dependency in
        switch dependency {
        case .product(let product): product.name == "Cuckoo"
        case .target(let target): target.name == "Cuckoo"
        @unknown default: false
        }
    }
}

/// The target names of a package target's dependencies, which the Cuckoofile names entries after.
private func targetNames(of dependencies: [TargetDependency]) -> [String] {
    dependencies.flatMap { dependency -> [String] in
        switch dependency {
        case .product(let product): product.targets.filter { $0 is SourceModuleTarget }.map(\.name)
        case .target(let target): [target.name]
        @unknown default: []
        }
    }
}

#if canImport(XcodeProjectPlugin)
import XcodeProjectPlugin

/// An Xcode target's Swift source file: its other sources, C, C++ or Objective-C, aren't the generator's to read.
private func isSwiftSource(_ file: File) -> Bool {
    file.type == .source && file.url.pathExtension == "swift"
}

/// The module name Xcode gives a target unless `PRODUCT_MODULE_NAME` sets another, which the plugin can't see: its
/// product's name, which `PRODUCT_NAME` sets and the target's name is by default, with each character a Swift
/// identifier can't have replaced by `_`, and `_` before a leading digit. A target renamed with
/// `PRODUCT_MODULE_NAME` alone keeps its product's name; the generator puts a target whose files the Cuckoofile's
/// `sources` table lists in that table's module instead.
private func defaultModuleName(of target: XcodeTarget) -> String {
    let productName = target.product?.name ?? target.displayName
    let name = String(productName.map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" })
    return name.first?.isNumber == true ? "_" + name : name
}

extension CuckooPlugin: XcodeBuildToolPlugin {
    func createBuildCommands(context: XcodePluginContext, target: XcodeTarget) throws -> [Command] {
        let projectDir = context.xcodeProject.directoryURL
        let configuration = try readCuckoofile(in: projectDir)

        // Xcode tells the plugin none of a target's dependencies, on the project's targets or on packages' products,
        // so the one entry is named after the test target and lists the files to mock in its `sources`, whichever
        // target or package declares them. Without it, or with one that lists no files, the target would compile no
        // mocks and say nothing. The line reader can misread an unusual Cuckoofile, so one that mentions `modules`
        // but where it finds no entry at all isn't an error here; an empty one, or one without `modules`, is.
        let entries = cuckoofileModuleNames(in: configuration)
        // Each test target's entry is named after it, and Xcode doesn't say which targets use Cuckoo: any target's
        // name can be one.
        let usableNames = Set(context.xcodeProject.targets.map(\.displayName))
        if let warning = unusedCuckoofileEntriesWarning(entries: entries, usableNames: usableNames) {
            Diagnostics.warning(warning)
        }
        let readerMayHaveMissedEntries = entries.isEmpty && configuration.contains("modules")
        if !readerMayHaveMissedEntries, !entries.contains(target.displayName) {
            throw XcodeTestTargetWithoutEntryError(testTarget: target.displayName, entries: entries.sorted(), listsNoSources: false)
        }
        if entries.contains(target.displayName), !cuckoofileEntry(named: target.displayName, listsSourcesIn: configuration) {
            throw XcodeTestTargetWithoutEntryError(testTarget: target.displayName, entries: entries.sorted(), listsNoSources: true)
        }

        // The project's targets, by the module name their product's name gives or the Cuckoofile's `sources` table
        // gives their files.
        let projectSources = context.xcodeProject.targets.flatMap { projectTarget in
            projectTarget.inputFiles.filter(isSwiftSource).map { ListedSource(swiftModule: defaultModuleName(of: projectTarget), url: $0.url) }
        }

        return try commandsPerModule(
            sourceModules: [SourceModule(name: target.displayName, sources: [])],
            declarationSources: projectSources,
            executableFactory: context.tool(named:),
            targetName: target.displayName,
            projectDir: projectDir,
            configuration: configuration,
            derivedSourcesDir: context.pluginWorkDirectoryURL,
            projectSources: projectSources.map(\.url)
        )
    }
}
/// An Xcode test target uses the plugin, but the Cuckoofile has no entry it generates.
struct XcodeTestTargetWithoutEntryError: Error, CustomStringConvertible {
    let testTarget: String
    let entries: [String]
    /// The test target's entry exists but lists no `sources`.
    let listsNoSources: Bool

    var description: String {
        let key = tomlKey(testTarget)
        let problem = listsNoSources
            ? "The Cuckoofile entry [modules.\(key)] lists no sources, so it mocks nothing."
            : "The Cuckoofile has no entry for the Xcode test target '\(testTarget)' (it has: \(entries.isEmpty ? "none" : entries.joined(separator: ", ")))."
        return problem + " In an Xcode project, name the entry after the test target and list the files to mock: "
            + "[modules.\(key)] with sources = [\"App/**/*.swift\"]. Xcode doesn't tell the plugin which targets or "
            + "packages a test target depends on."
    }
}
#endif

struct SourceModule {
    let name: String
    let sources: [URL]
    /// The Swift module the sources are compiled into, and its directory, where it's certain: not for a test
    /// target's own entry, which gathers the sources of all its dependencies, nor for an Xcode target, whose
    /// product's name may differ from its module. The Cuckoofile entry may list files from elsewhere, which belong
    /// to other modules.
    let swiftModule: (name: String, directory: URL)?
    /// The sources passed to the generator, each with its Swift module where it's certain.
    let listedSources: [ListedSource]

    init(name: String, sources: [URL], swiftModule: (name: String, directory: URL)? = nil, listedSources: [ListedSource]? = nil) {
        self.name = name
        self.sources = sources
        self.swiftModule = swiftModule
        self.listedSources = listedSources ?? sources.map { ListedSource(swiftModule: swiftModule?.name, url: $0) }
    }
}

private func commandsPerModule(
    sourceModules: [SourceModule],
    declarationSources: [ListedSource],
    executableFactory: (String) throws -> PluginContext.Tool,
    targetName: String,
    projectDir: URL,
    configuration: String,
    derivedSourcesDir: URL,
    projectSources: [URL]
) throws -> [Command] {
    let configurationURL = projectDir.appending(path: "Cuckoofile.toml")
    let executable = try executableFactory("CuckooGenerator").url

    // One list for every command: each reads the modules its own files need.
    let declarations = try declarationsArguments(declarationSources, listURL: derivedSourcesDir.appending(component: "Declarations.txt"))
    // Two products may share a target: its module is generated once.
    var seen: Set<String> = []
    let sourceModules = sourceModules.filter { seen.insert($0.name).inserted }
    return try sourceModules.map { sourceModule -> Command in
        let outputURL = derivedSourcesDir.appending(component: "GeneratedMocks_\(sourceModule.name).swift")
        // The mocks of each Swift module get a file of their own, which imports only what that module's sources do,
        // where the entry's files belong to several: a type two of them declare would be ambiguous in one file.
        let listsOwnSources = cuckoofileEntry(named: sourceModule.name, listsSourcesIn: configuration)
        let swiftModules = listsOwnSources
            ? cuckoofileSourceModules(of: sourceModule.name, in: configuration)
            : sourceModule.listedSources.compactMap(\.swiftModule).reduce(into: []) { modules, module in
                if !modules.contains(module) { modules.append(module) }
            }
        let moduleOutputs = swiftModules.count < 2 ? [] : swiftModules.map { module in
            (module: module, url: derivedSourcesDir.appending(component: "GeneratedMocks_\(sourceModule.name)+\(module).swift"))
        }
        // The Cuckoofile module mocks these files unless it lists its own `sources`.
        let sourcesListURL = derivedSourcesDir.appending(component: "Sources_\(sourceModule.name).txt")
        let listing = try sourcesArguments(sourceModule.listedSources, listURL: sourcesListURL)

        return .buildCommand(
            // SwiftPM names a command by its display name and arguments, so two test targets that depend on the same
            // module would get one command between them without the target's name here.
            displayName: "Generate Cuckoo mocks for \(sourceModule.name) in \(targetName)",
            executable: executable,
            // The Cuckoofile is named outright, so the generator doesn't depend on finding it through `PROJECT_DIR`.
            arguments: ["--configuration", configurationURL.path(percentEncoded: false)] + listing.arguments + declarations.arguments,
            environment: [
                "PROJECT_DIR": projectDir.path(percentEncoded: false),
                "CUCKOO_OVERRIDE_OUTPUT": outputURL.path(percentEncoded: false),
                "CUCKOO_MODULE_OUTPUTS": moduleOutputs.isEmpty ? nil : moduleOutputs
                    .map { "\($0.module)\t\($0.url.path(percentEncoded: false))" }
                    .joined(separator: "\n"),
                "CUCKOO_MODULE_NAME": sourceModule.name,
                // A generator built from source with code coverage (an Xcode scheme gathering it) writes its profile
                // here: the sandbox lets it write only in the plugin's work directory.
                "LLVM_PROFILE_FILE": derivedSourcesDir.appending(component: "CuckooGenerator-%m.profraw").path(percentEncoded: false),
                // The generated file imports the sources' types from it by name; see `sources` in Source/Cuckoo.docc/Cuckoofile.md.
                "CUCKOO_SOURCE_MODULE": sourceModule.swiftModule?.name,
                "CUCKOO_SOURCE_MODULE_DIRECTORY": sourceModule.swiftModule?.directory.path(percentEncoded: false),
            ].compactMapValues { $0 },
            // An entry that lists its own `sources` may read any file its mocks can use, so the command depends on all
            // of them, `projectSources`: otherwise editing one wouldn't regenerate the mocks. In an Xcode project,
            // which doesn't say which targets a test target depends on, those are every target's files.
            inputFiles: [configurationURL] + listing.inputFiles + declarations.inputFiles + sourceModule.sources
                + (listsOwnSources ? projectSources : []),
            outputFiles: [outputURL] + moduleOutputs.map(\.url)
        )
    }
}

/// Library and executable targets can be mocked: a test target may depend on, and `@testable import`, either.
private func isMockable(_ kind: ModuleKind) -> Bool {
    kind == .generic || kind == .executable
}

struct MissingCuckoofileError: Error, CustomStringConvertible {
    let directory: URL

    private var path: String {
        let path = directory.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    var description: String {
        "Cuckoo's build plugin needs a Cuckoofile.toml in \(path), the folder of the "
            + "package or Xcode project whose target uses the plugin. Add one with a [modules.<Name>] entry for each "
            + "module to mock; see Cuckoo's Getting Started article."
    }
}

/// The Cuckoofile next to the package or Xcode project, which the generator reads too. A missing one is an error
/// here, where it can say what to add, instead of a failed generator run.
private func readCuckoofile(in directory: URL) throws -> String {
    let url = directory.appending(path: "Cuckoofile.toml")
    guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
        throw MissingCuckoofileError(directory: directory)
    }
    return try String(contentsOf: url, encoding: .utf8)
}
