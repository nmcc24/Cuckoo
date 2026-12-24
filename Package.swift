// swift-tools-version:6.3

import PackageDescription

// Our own targets treat warnings as errors (roadmap Phase 2 item 6). SwiftPM ignores warning-control
// settings in packages fetched by URL, so this never fails the build of a project that depends on Cuckoo
// that way. A local path dependency does get the setting.
// They also adopt the Swift 7 upcoming features that only change what compiles (roadmap Phase 3.5).
// The behaviour-changing ones are covered by the CI job that adds them, comma-separated,
// through `CUCKOO_UPCOMING_FEATURES`.
let swiftSettings: [SwiftSetting] = [
    .treatAllWarnings(as: .error),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("ImmutableWeakCaptures"),
] + (Context.environment["CUCKOO_UPCOMING_FEATURES"] ?? "")
    .split(separator: ",")
    .map { .enableUpcomingFeature(String($0)) }

/// Where the plugins' generator comes from. Master builds it from source. The release workflow's tagged commit sets
/// `prebuiltGenerator` to the release's `artifactbundle` (roadmap Phase 5 item 2), so plugin users don't compile
/// swift-syntax; `scripts/smoke-test-artifactbundle.sh` sets a local bundle to test one before it's released.
enum GeneratorBinary {
    case remote(url: String, checksum: String)
    case local(path: String)
}

let prebuiltGenerator: GeneratorBinary? = .remote(url: "https://github.com/nmcc24/Cuckoo/releases/download/3.0.0-beta.10/CuckooGenerator.artifactbundle.zip", checksum: "2719f0ed6d4a5bdc6773b4ef2fa8afca0236292d5840d86b91d787f3efd8d1fa")

/// A local bundle the runtime tests use instead of building the generator, as a path inside the package, such as
/// `bundle/CuckooGenerator.artifactbundle`: a sanitized build would otherwise build and instrument the generator and
/// swift-syntax too. `scripts/test-with-prebuilt-generator.sh` sets it; master's manifest is unchanged without it.
let testGeneratorBundle = prebuiltGenerator == nil ? Context.environment["CUCKOO_TEST_PREBUILT_GENERATOR"] : nil
let generatorBinary = prebuiltGenerator ?? testGeneratorBundle.map { GeneratorBinary.local(path: $0) }

/// The plugins find the generator by its executable's name, `CuckooGenerator`, which the bundle's executable has too.
let generator: Target.Dependency = generatorBinary == nil ? "CuckooGenerator" : "CuckooGeneratorBinary"
/// With a prebuilt generator, the package declares neither the generator's source target nor its dependencies, so
/// swift-syntax doesn't constrain what a user's other packages, such as macro packages, resolve it to. Nor does a
/// release declare the test targets and the test-only plugin, which a user's build would otherwise compile; a test
/// bundle keeps the runtime's.
let buildsGenerator = generatorBinary == nil
let declaresTests = prebuiltGenerator == nil
let generatorBinaryTargets: [Target] = switch generatorBinary {
case .remote(let url, let checksum): [.binaryTarget(name: "CuckooGeneratorBinary", url: url, checksum: checksum)]
case .local(let path): [.binaryTarget(name: "CuckooGeneratorBinary", path: path)]
case nil: []
}

let package = Package(
    name: "Cuckoo",
    platforms: [
        .iOS("17.0"),
        .tvOS("17.0"),
        .macOS("14.0"),
        .watchOS("10.0"),
    ],
    products: [
        .library(
            name: "Cuckoo",
            targets: ["Cuckoo"]
        ),
        .plugin(
            name: "CuckooPlugin",
            targets: ["CuckooPlugin"]
        ),
    ],
    dependencies: !buildsGenerator ? [] : [
        // Up to the next major release, so Cuckoo resolves alongside users' other packages. Packages still
        // at 0.x may break in a minor release, so they stop at the next minor one. The lockfiles pin exact revisions.
        .package(url: "https://github.com/swiftlang/swift-syntax", "603.0.0"..<"605.0.0"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
        .package(url: "https://github.com/dduan/TOMLDecoder", .upToNextMinor(from: "0.4.5")),
    ],
    targets: [
        .target(
            name: "Cuckoo",
            path: "Source",
            swiftSettings: swiftSettings
        ),
    ] + (!buildsGenerator ? [] : [
        .executableTarget(
            name: "CuckooGenerator",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftBasicFormat", package: "swift-syntax"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "TOMLDecoder", package: "TOMLDecoder"),
            ],
            path: "Generator/Sources",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "CuckooGeneratorTests",
            dependencies: [
                "CuckooGenerator",
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ],
            path: "Generator/Tests",
            exclude: ["Snapshots"],
            swiftSettings: swiftSettings
        ),
    ]) + (!declaresTests ? [] : [
        // The runtime test suite, laid out the way users consume Cuckoo: the code under test is a plain
        // module, and `CuckooPlugin` generates one mocks file per module it depends on, configured in
        // Cuckoofile.toml.
        .target(
            name: "CuckooTestSources",
            path: "Tests/Swift/Source",
            swiftSettings: swiftSettings
        ),
        // Its Cuckoofile entry lists no `sources`, so the plugin's `--sources-list` picks its files.
        .target(
            name: "CuckooPluginTestSources",
            path: "Tests/Plugin/Source",
            swiftSettings: swiftSettings
        ),
        // Built with MainActor default isolation; its Cuckoofile entry sets `defaultIsolation` to match.
        .target(
            name: "CuckooMainActorTestSources",
            path: "Tests/MainActor/Source",
            swiftSettings: swiftSettings + [.defaultIsolation(MainActor.self)]
        ),
        .target(
            name: "CuckooMocks",
            dependencies: ["Cuckoo", "CuckooTestSources", "CuckooPluginTestSources", "CuckooMainActorTestSources"],
            path: "Tests/Swift/Mocks",
            swiftSettings: swiftSettings,
            plugins: ["CuckooPlugin"]
        ),
        .testTarget(
            name: "CuckooTests",
            dependencies: ["Cuckoo", "CuckooTestSources", "CuckooPluginTestSources", "CuckooMainActorTestSources", "CuckooMocks"],
            path: "Tests",
            exclude: ["Swift/Source", "Swift/Mocks", "Plugin/Source", "MainActor", "SingleFile", "Split"],
            swiftSettings: swiftSettings
        ),
        // A test-only plugin generates every Cuckoofile module into one file, as the generator does for modules that
        // share an `output`, which merges the imports of all the sources.
        .target(
            name: "CuckooSingleFileMocks",
            dependencies: [
                "Cuckoo", "CuckooTestSources", "CuckooPluginTestSources", "CuckooMainActorTestSources",
                "CuckooSplitCore", "CuckooSplitShop", "CuckooSplitPay",
            ],
            path: "Tests/SingleFile/Mocks",
            swiftSettings: swiftSettings,
            plugins: ["CuckooSingleFileTestPlugin"]
        ),
        .testTarget(
            name: "CuckooSingleFileTests",
            dependencies: ["Cuckoo", "CuckooTestSources", "CuckooPluginTestSources", "CuckooMainActorTestSources", "CuckooSingleFileMocks"],
            path: "Tests/SingleFile",
            exclude: ["Mocks", "Plugin"],
            swiftSettings: swiftSettings
        ),
        // An entry whose sources span three modules gets one mocks file per module, which must build without a
        // warning: under `InternalImportsByDefault`, each import is public only where a public mock needs it. Swift 5
        // mode with the upcoming features, as many apps' test targets are.
        .target(name: "CuckooSplitCore", path: "Tests/Split/Core", swiftSettings: swiftSettings),
        .target(name: "CuckooSplitShop", dependencies: ["CuckooSplitCore"], path: "Tests/Split/Shop", swiftSettings: swiftSettings),
        .target(name: "CuckooSplitPay", dependencies: ["CuckooSplitCore"], path: "Tests/Split/Pay", swiftSettings: swiftSettings),
        .target(
            name: "CuckooSplitMocks",
            dependencies: ["Cuckoo", "CuckooSplitCore", "CuckooSplitShop", "CuckooSplitPay"],
            path: "Tests/Split/Mocks",
            swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)],
            plugins: ["CuckooPlugin"]
        ),
        .testTarget(
            name: "CuckooSplitTests",
            dependencies: ["Cuckoo", "CuckooSplitCore", "CuckooSplitShop", "CuckooSplitPay", "CuckooSplitMocks"],
            path: "Tests/Split/Tests",
            swiftSettings: swiftSettings
        ),
        .plugin(
            name: "CuckooSingleFileTestPlugin",
            capability: .buildTool(),
            dependencies: [generator],
            path: "Tests/SingleFile/Plugin"
        ),
    ]) + [
        .plugin(
            name: "CuckooPlugin",
            capability: .buildTool(),
            dependencies: [generator],
            path: "Generator/Plugin"
        ),
    ] + generatorBinaryTargets
)
