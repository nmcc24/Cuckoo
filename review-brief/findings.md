# Independent review of Cuckoo 3 on master 8b8c902

Reviewed: `master` at 8b8c902 (2026-12-18), after https://github.com/nmcc24/Cuckoo/pull/96 merged.
This round ran on Opus, not Fable, because Fable needed usage credits. Five reviewers each took one area: generator,
runtime, plugin and consumer experience, CI and release, docs. They worked on the Mac in copies of a pristine
worktree, with Xcode 27.3 / Swift 6.4.4, the iOS 17.5 simulator, and Docker `swift:6.3` / `swift:6.4` (arm64).

I reproduced every Medium myself in a fresh copy (noted "re-verified"). The Lows are each reviewer's own
reproduction or reading. Duplicates are merged. Sizes are S / M / L. Each item gives the simplest change and, where
one is viable, a remove-or-document alternative; nmcc24 picks the disposition.

Totals: **0 High, 5 Medium, 13 Low.**

## High

None.

## Medium

### 1. The iOS 17.5 check crashes on master, so it can't gate the Swift 5.10 runtime
- **Where:** `Tests/Swift/GenericProtocolTest.swift:406`. That line declares
  `ConvertClosure = @MainActor @Sendable (Int, String) async throws -> sending Int?`. Three tests use it:
  `convertToOutputStubbing()` (:425), `convertToOutputDefaultImplementation()` (:444) and
  `structDefaultImplementation()` (:465). The protocol is at `Tests/Swift/Source/GenericProtocol.swift:50-54`.
- **What's wrong:** this is the known `sending`-result compiler bug (a settled decision), but it stops the suite
  being useful on the one runtime only the Mac covers.
  - On iOS 17.5 (21F79, Debug), xctest crashes with EXC_BAD_ACCESS in a `type metadata accessor for @MainActor
    @Sendable` frame inside those three tests.
  - Each crash takes down the parallel tests in flight. The full `CuckooTests` run ends `TEST EXECUTE FAILED`
    with about 45 unrelated tests listed as failing (IsolationTests, InOrderTests, TaskGroupBodyTests…). A real
    iOS 17 regression would be hidden in that noise.
  - With `-skip-testing:` for the three tests, 487 tests pass.
- **Evidence:**
  - The reviewer ran the full scheme (exit 65, 10 crash restarts).
  - Re-verified: `-only-testing:CuckooTests/GenericProtocolTest` on a fresh 17.5 simulator fails with
    "Exceeded max restart count of 2. (Underlying Error: Crash: xctest at specialized static
    Runner._applyScopingTraits…)", right after those three tests start.
- **Change (S):** gate the three tests with `.enabled(if:)` on an iOS 18 / macOS 15 / tvOS 18 / watchOS 11
  availability check, with a comment pointing at the known bug.
- **Alternative (S):** document the three `-skip-testing:` arguments in CLAUDE.md's iOS 17.5 step. The suite
  stays red for anyone else who runs it there.
- **Decision (nmcc24, 2026-12-18):** the change: gate the three tests.

### 2. In Xcode the plugin gets no target dependencies, so the documented package-product path generates nothing
- **Where:**
  - `Generator/Plugin/CuckooPlugin.swift:157-178` (the `.product` and `.target` cases), `:184-201` (the dependency
    scan behind `usableNames`) and `:227-230` (`productTargets`).
  - The docs at `Source/Cuckoo.docc/Cuckoofile.md:37-38` ("Xcode tells the plugin about a test target's package
    products") and `:70`.
- **What's wrong:**
  - In an XcodeGen project, a test target depends on two project targets, a multi-target product of a local
    package, and Cuckoo.
  - An entry named after a module of that product, written as the docs describe, generates nothing. The plugin
    warns "The Cuckoofile's entry 'ExtCore' names no target…", then the build fails with
    `cannot find 'MockAuthenticator' in scope`.
  - A debug warning in a copy of the plugin prints `target.dependencies.count` as 0 for every target in the
    project, so that code never runs in Xcode.
  - `Fixtures/XcodeProject` has no package-product dependency, so CI can't see this.
  - Unverified: whether a project made in Xcode's own UI rather than XcodeGen behaves differently.
- **Evidence:**
  - The reviewer verified this on Xcode 27.3 (27C47).
  - Re-verified: `REVDEBUG App Tests deps=0` and `REVDEBUG MixedTests deps=0`, then
    `Cannot find 'MockAuthenticator' in scope` and `Cannot find 'MockTokenStore' in scope`.
- **Workaround (verified):** list the package's files in the test target's own entry:
  `sources = { ExtCore = ["../Ext Pkg/Sources/ExtCore/*.swift"] }`, plus `imports`.
- **Change, removing code (S):** drop the dependency handling from the Xcode entry point. Fix both doc passages
  to say that in Xcode every entry, package products included, is the test target's own and lists `sources`.
- **Alternative (S–M):** keep the code, fix the docs, and add a package-product dependency to
  `Fixtures/XcodeProject` so CI shows what Xcode really passes.
- **Re-verified (2026-12-18) on a project created in Xcode 27.3 itself** (not XcodeGen): the test target declares
  two target dependencies and two package products, yet the plugin gets `deps=0` for every target, and the
  documented entries generate nothing. Xcode first saved the project in its new `project.xcproj` format; nmcc24
  switched it to the classic `project.pbxproj` before the plug-in was added, so the check ran on the classic
  format. A plugin project in the new format is untested here and in CI.
- **Decision (nmcc24, 2026-12-18):** remove the dependency handling from the Xcode entry point, and document that
  in Xcode every entry is the test target's own and lists `sources` (S).
  Also give `Fixtures/XcodeProject` a local package-product dependency that its test target mocks through
  `sources`, so CI covers the documented Xcode path (S). If a future Xcode passes dependencies, support can come
  back with a fixture that proves it.

### 3. Same-named mocked types in two modules can't share a test target, and `mockPrefix` doesn't fix it
- **Where:** `Generator/Sources/Internal/Builders/NopImplStubBuilder.swift:10`. The stub is named
  `container.derivedName("", "Stub")`, which ignores the module's `mockPrefix`/`mockSuffix`. Not mentioned in
  `Source/Cuckoo.docc/Cuckoofile.md:192-195`.
- **What's wrong:**
  - Modules `Core` and `Shop` (Shop depends on Core) each declare `public protocol Service`, and the test target
    has `[modules.Core]` and `[modules.Shop]`.
  - The two per-module mock files share one test module, so both `MockService` and `ServiceStub` are declared
    twice.
  - `[modules.Shop.options] mockPrefix = "ShopMock"` renames the mock but not the stub, so the build still fails.
  - The same happens when a test target's own entry and a dependency's entry mock the same module.
  - The only ways out are `exclude` or a separate test target.
  - The per-module files (2026-12-14) solve same-named *referenced* types, not same-named *mocked* ones. Related:
    Medium 4.
- **Evidence:**
  - The reviewer verified this on macOS with SwiftPM and Xcode 27.3.
  - Re-verified on a minimal package: with `mockPrefix = "ShopMock"` the build fails only with
    `invalid redeclaration of 'ServiceStub'` (×4). Without it, `MockService` clashes as well.
- **Change, document (S):** state the limit next to `mockPrefix` and in the per-module paragraph: use `exclude`
  or separate test targets.
- **Alternative (S–M):** when a module's naming isn't the default, name the stub `<prefix><Type><suffix>Stub`, so
  a per-module `mockPrefix` resolves the clash. Default naming keeps `<Type>Stub`. This touches the generator,
  the generated defaults, the docs and a fixture.
- **Further option discussed (L):** remove `<Type>Stub` and let a mock serve default values itself. Not chosen.
- **Decision (nmcc24, 2026-12-18):** remove the generated stub (L), in its own beta right after this round's
  fixes: a mock serves default values itself (e.g. `MockService().withDefaultValues()`), so there is no second
  name to clash. Prefixing (S–M) and nesting (M) were not chosen.

### 4. A parent protocol from another module gets the child module's same-named type
- **Where:** `Generator/Sources/CLI/Generator.swift:72-117` (`PreparedModule.imports`: the module's own types are
  imported by name), with `parentFiles` at `:145-170`. This contradicts `Source/Cuckoo.docc/Cuckoofile.md:64-69`.
- **What's wrong:**
  - An entry has `sources = { A = [...], B = [...] }`.
  - A declares `public struct Item` and `public protocol Base { func handle(_ item: Item) -> Int }`.
  - B imports A, declares its own `public struct Item`, and `public protocol Child: Base {}`.
  - B's mocks file has `import struct B.Item`, so the members `MockChild` inherits from `Base` take `B.Item`
    where `Base` wants `A.Item`.
  - Run by hand into one output file, it fails with `'Item' is ambiguous for type lookup` instead.
  - Not a beta.6 regression (beta.6 was ambiguous too), but the per-module split doesn't cover this shape.
- **Workaround (verified by the reviewer):** write `A.Item` in A's source. That also compiles with
  InternalImportsByDefault, and in Swift 5 mode with warnings as errors.
- **Evidence:**
  - The reviewer verified this on macOS 6.4.
  - Re-verified through the SwiftPM plugin: `GeneratedMocks_T+B.swift` fails with
    `cannot convert value of type 'B.Item' to expected argument type 'A.Item'`,
    `type 'MockChild' does not conform to protocol 'Base'` and
    `type 'ChildStub' does not conform to protocol 'Base'`.
- **Change, document (S):** document the limit and the workaround (qualify the name in the parent's module)
  next to `Cuckoofile.md:64-69`.
- **Alternative (M):** qualify the clashing type names in members merged from another module's parent.
- **Decision (nmcc24, 2026-12-18):** handled by the module-qualifying follow-up workstream.

### 5. A non-escaping `@isolated(any)` closure parameter crashes or fails the compiler
- **Where:** the mock forwards the closure through `withoutActuallyEscaping`, and
  `Generator/Sources/Internal/Crawlers/Crawler.swift:1461` (`skipsUnrecordable`) has no check for this shape.
  Fixture 36 covers only the escaping form.
- **What's wrong:**
  - A protocol with `func run(_ operation: @isolated(any) () async -> Int) async -> Int` breaks the build of the
    test target.
  - On Swift 6.4, swiftc segfaults with no error printed ("While emitting withoutActuallyEscaping thunk").
  - On Swift 6.3 it fails with `withoutActuallyEscaping is currently unimplemented for '@isolated(any)' function
    values`.
  - The class-method and `@Sendable` forms fail too.
- **Evidence:**
  - The reviewer verified this on macOS 6.4.4 and Linux `swift:6.3`.
  - Re-verified: the fixture matrix with only that fixture prints
    `FAIL 200_IsolatedAnyNonEscaping errors=? swiftc exited with 139 and printed no error`.
- **Change (S):** treat the shape like the other members the mock can't record: warn; a class mock keeps the
  real implementation, and the protocol isn't mocked. Add the reviewer's fixture
  (`200_IsolatedAnyNonEscaping.swift`).
- **Alternative (S):** document it as unsupported. A user whose protocol has one still gets a compiler crash
  with no message, so this is weaker than the change.
- **Further option discussed (M):** record a placeholder for the closure argument, which matches only `any()`,
  and pass the real closure to the stub outside the argument tuple, so the member stays mockable.
- **Decision (nmcc24, 2026-12-18):** record a placeholder (M). `thenReturn`, `verify` with `any()` and call
  counts work, and only a `then { op in … }` that calls the closure may not. Also file a Swift issue with the
  four-line repro (`withoutActuallyEscaping` on an `@isolated(any)` closure segfaults swiftc 6.4; 6.3 reports it
  unimplemented).

## Low

### 6. The mock's advice for parents outside the sources doesn't compile for protocols with associated types (Low–Medium)
- **Where:** the comment emitted at `Generator/Sources/Internal/Builders/MockBuilder.swift:68-73`.
  `__DefaultImplCaller` (`TypeErasureBuilder.swift`) also conforms to the protocol.
- **What's wrong:**
  - Take `protocol Record: Decodable { associatedtype Value; init(value: Value); … }`, plus the extensions to
    the mock and stub that the comment asks for.
  - The build fails with `type 'MockRecord.__DefaultImplCaller' does not conform to protocol 'Decodable'`.
  - Extending `MockRecord.__DefaultImplCaller` too fixes it, but that name is internal and undocumented.
  - Real code hits this: swift-argument-parser's `ParsedWrapper`.
  - Verified by the reviewer on macOS (fixture 202).
- **Change (S):** name `__DefaultImplCaller` in the comment, and in the docs passage on outside parents.
- **Decision (nmcc24, 2026-12-18):** name `__DefaultImplCaller` in the comment and the docs passage.

### 7. A conditionally Copyable generic with a ~Copyable argument is treated as Copyable
- **Where:** `Generator/Sources/Internal/Crawlers/Crawler.swift:1565`, `:1895`.
- **What's wrong:**
  - `Holder<T: ~Copyable>: ~Copyable` with `extension Holder: Copyable where T: Copyable`, and a parameter
    `borrowing Holder<Ticket>` where `Ticket` is ~Copyable.
  - The mock gets 19 errors, the first `parameter of noncopyable type 'Holder<Ticket>' must specify ownership`.
  - Verified by the reviewer on macOS 6.4 and Linux 6.3 (fixture 201).
- **Change (S):** treat such a type as ~Copyable when one of its generic arguments is.
- **Alternative (S):** document it.
- **Decision (nmcc24, 2026-12-18):** fix it: such a type is ~Copyable when one of its generic arguments is.

### 8. A test's `.cuckoo(defaultValues:)` drops its suite's default values
- **Where:** `Source/Configuration/CuckooTrait.swift:34-39` (`configuration.defaultValues = defaultValues`).
- **What's wrong:**
  - A suite registers 42 for `Int` with `@Suite(.cuckoo(defaultValues:))`, and one of its tests registers `"x"`
    for `String` with `@Test(.cuckoo(defaultValues:))`.
  - Inside that test, `Int`'s default is 0, not 42: the test's values replace the suite's.
  - The docs describe merging for a mock's creating scope (`StubbingAndVerification.md:224-226`).
  - Verified by the reviewer on macOS (debug and `-c release`) and on iOS 17.5.
- **Change (S):** `configuration.defaultValues = defaultValues.withFallback(configuration.defaultValues)`, plus a
  test.
- **Alternative (S):** document that a test's values replace its suite's.
- **Decision (nmcc24, 2026-12-18):** the change: a test's values fall back to its suite's, plus a test.

### 9. Public API that only Cuckoo's own tests use
- **Where:**
  - `Source/Stubbing/Stub.swift:2` (`public protocol Stub`)
  - `Source/Stubbing/StubCall.swift:10` (`ConcreteStubCall` and its init at :29)
  - `Source/Matching/CallMatcher.swift:19` (`init(name:numberOfExpectedCalls:compareCallsFunction:)`, from
    Cuckoo 2)
  - `Source/Cuckoo.docc/Cuckoo.md:226-237` curates them as "public because generated mocks use them".
- **What's wrong:**
  - No generated mock and no doc uses them.
  - In a copy with all three made internal, every target builds with 0 warnings (generated mocks included), and
    `swift test` passes: 505 runtime and 218 generator tests.
  - The only change needed was `@testable import Cuckoo` in two test files.
  - `StubCall` stays public, because `CallMatcher`'s closure takes `[any StubCall]`.
  - Verified by the reviewer on macOS.
- **Change, remove (S):** make them internal, and drop them from the landing page.
- **Alternative (S):** keep them public and correct the landing page's claim.
- **Decision (nmcc24, 2026-12-18):** remove: make them internal, and drop them from the landing page.

### 10. A SwiftPM test target's own entry goes by the target's name, every other entry by the module name
- **Where:** `Generator/Plugin/CuckooPlugin.swift:35-39` (`selfModule` uses `target.name`), with `:43` and
  `:46-56`. The docs at `Source/Cuckoo.docc/Cuckoofile.md:29-31` say entries use module names.
- **What's wrong:**
  - For a test target `More-Tests`, the documented `[modules.More_Tests]` generates nothing. The warning
    doesn't say which name to use, and the build fails with `cannot find 'AltStore' in scope`.
  - `[modules."More-Tests"]` works.
  - A dependency `Pay-Kit` is the other way round: it needs `[modules.Pay_Kit]`.
  - Verified by the reviewer on macOS SwiftPM.
- **Change (S):** document that the test target's own entry uses the target's name, as in Xcode.
- **Alternative (S):** also accept the module name, by adding `(target as? SourceModuleTarget)?.moduleName` to
  `generated` and the self module.
- **Decision (nmcc24, 2026-12-18):** one rule: every entry is named after its target, both the test target's own
  entry and a dependency's (`[modules.Pay-Kit]`, a valid TOML bare key; only names with spaces need quotes). The
  plugin keys dependencies' entries on the target's name instead of the module's (S). An entry spelled with the
  module name gets a warning naming the target to use. The module name is not also accepted. Keys of a
  `sources` table stay module names.

### 11. `exclude` silently ignores qualified names and entries that match nothing
- **Where:** `Generator/Sources/CLI/Generator.swift:843-849`.
- **What's wrong:**
  - `exclude = ["App.Settings.Store"]` still mocks the type.
  - `"Store"` drops every nested `Store`.
  - Neither gives a warning.
  - Same root as the prior review's #41. Verified by the reviewer.
- **Change (S):** warn for an entry that matches nothing.
- **Alternative (S):** document "simple names only".
- **Decision (nmcc24, 2026-12-18):** keep both `exclude` and `regex` (S–M).
  - `exclude` matches a type's qualified name within its module exactly (`Store` is the top-level type,
    `Settings.Store` the nested one). A module prefix is allowed in an entry whose `sources` table spans several
    modules.
  - Every `exclude` entry and `regex` pattern that matches nothing gets a warning naming it.
  - `regex` matches against the same qualified name, so both options mean the same thing by a type's name.
  - The same qualified name keys `unmockedProtocols` (the prior review's #41).

### 12. The isolated-parameter warning names the closure `'_'`
- **Where:** `Generator/Sources/Internal/Crawlers/Crawler.swift:1469` uses `firstName`.
- **What's wrong:** for `_ body: …`, the warning reads `'_'`. Verified by the reviewer.
- **Change (S):** `(closure.secondName ?? closure.firstName).text`.
- **Decision (nmcc24, 2026-12-18):** fix it, with a test for the warning text.

### 13. Removal candidate: `Glob.Behavior`
- **Where:** `Generator/Sources/CLI/Glob.swift:20-45` and the branches that read it.
- **What's wrong:** every caller uses the default behaviour. The four flags and the directory cache are
  leftovers from the adapted gist. Verified by the reviewer by reading the callers.
- **Change, remove (S):** drop them.
- **Decision (nmcc24, 2026-12-18):** remove `Glob.Behavior` and the code that reads it.

### 14. Cookbook's "Wait for work the code under test starts" example doesn't compile
- **Where:** `Source/Cuckoo.docc/Cookbook.md:66-72`, used at `:81`.
- **What's wrong:**
  - `@MainActor final class FeedViewModel { let service: any FeedService … }` has no initializer, but the test
    calls `FeedViewModel(service:)`.
  - The build fails with `class 'FeedViewModel' has no initializers`.
  - It's the same in beta.7.
  - Verified by the reviewer on macOS, in a consumer package built with the plugin.
- **Change (S):** add `init(service: any FeedService) { self.service = service }` to the snippet.
- **Decision (nmcc24, 2026-12-18):** add the initializer to the snippet.

### 15. The docs say CI doesn't test Swift 5 mode and that every test target is Swift 6; `CuckooSplitMocks` is Swift 5
- **Where:**
  - `README.md:45-46` and `:80` ("in the Swift 6 mode like everything else")
  - `Source/Cuckoo.docc/GettingStarted.md:13-14`
  - `Source/Cuckoo.docc/MigratingFromCuckoo2.md:17-19`
  - `Package.swift:157-163` (`CuckooSplitMocks` uses `.swiftLanguageMode(.v5)`)
- **What's wrong:**
  - CI builds that target in Swift 5 mode with warnings as errors, contrary to the docs.
  - What CI really leaves out is `Sendable` and actor mocks in Swift 5 mode.
  - The requirement itself holds: the doc examples compile warning-free in Swift 5 mode with `StrictConcurrency`
    and `InferSendableFromCaptures`. Verified by the reviewer.
- **Change (S):** fix `README.md:80`, and reword the requirement to "which CI tests only for a few plain mocks".
- **Alternative (S):** fix `README.md:80` only.
- **Decision (nmcc24, 2026-12-18):** fix `README.md:80`, and reword the requirement in the README, Getting Started
  and the migration guide.

### 16. The roadmap describes things that aren't so
- **Where:** `docs/SWIFT6_ROADMAP.md`:
  - `:451`, also `:454` and `:506`: "builds macOS universal". The release builds macOS arm64 only (prior
    finding 61, not fixed here).
  - §3.1 item 10 (`:134-136`): a `.cuckooMocks` reset trait and `confirmation`-style helpers, neither built.
  - Item 8 (`:131`): `thenCallRealImplementation()` for default-implementation mocks; it exists only for class
    mocks.
- **What's wrong:** these read as done or planned but don't match the code. Verified by the reviewer by reading
  the code.
- **Change (S):** write "macOS arm64 (universal until the Xcode 27 step)" at `:451`, and mark the two §3.1
  bullets as not built.
- **Alternative (S):** one line atop §3 saying it's the original design, and the Phase sections and DocC are
  authoritative.
- **Decision (nmcc24, 2026-12-18):** two steps.
  - Now (S): fix the three wrong statements: macOS arm64 at `:451`, `:454` and `:506`; mark the two §3.1 bullets
    as not built; `thenCallRealImplementation()` is for class mocks only.
  - At 3.0.0 (S–M): replace the roadmap with a short document of two sections. "Decisions that stand" holds
    D1–D4, the toolchain floor and the settled items. "Open follow-ups" has one line each, removed when done.
    The rest is deleted, since its history lives in git, the PRs and the CHANGELOG. CLAUDE.md's "read the roadmap
    first" then points at the new document.

### 17. The Xcode fixture's test-target count disagrees in three places
- **Where:**
  - `.github/workflows/test.yml:311-312` says "two test targets".
  - `CLAUDE.md:48` says "three".
  - `Fixtures/XcodeProject/project.yml:41-101` has four (OrdersTests, LedgerTests, CoreTests, Shop Tests), all
    using the plugin.
- **What's wrong:** the counts disagree. Verified by the reviewer by reading the files.
- **Change (S):** drop the count in both places ("whose test targets use the plugin"), or say four.
- **Decision (nmcc24, 2026-12-18):** drop the count in `test.yml` and CLAUDE.md.

### 18. The Linux bundle build compiles swift-syntax and the generator twice (CI time only)
- **Where:** `scripts/build-artifactbundle.sh:44`, used by `bundle_linux` (`test.yml:164`) and the release's
  Linux legs (`release.yml:110`).
- **What's wrong:**
  - Swift 6.3's native build system builds a host copy of the plugin's tool, then the product, so everything is
    optimized twice. The step took 13m20s in run 50239468808.
  - The output is correct.
  - `--build-system swiftbuild` on `swift:6.3-jammy` fails to link with `--static-swift-stdlib`
    (`undefined reference to '$s15Synchronization12_MutexHandleV9_lockSlowyys6UInt32VF'`).
  - Verified by the reviewer in Docker `swift:6.3-jammy` (arm64).
- **Change, document (S):** accept it, and note it in the script's header.
- **Alternative (S–M):** revisit when the Linux build moves to Swift 6.4's swiftbuild (untested).
- **Measured on the Mac (2026-12-18, arm64 Docker, scratch copies of 8b8c902):**
  - Today's build (`swift:6.3-jammy`, native): 477 s. The log shows a `CuckooGenerator-tool` link, then a second
    full build.
  - (a) `swift:6.3-jammy`, native, `Package.swift` declaring only the generator under an environment variable:
    about 4 min, swift-syntax compiled once.
  - (b) `swift:6.4-jammy`, swiftbuild, unchanged manifest, `--static-swift-stdlib`: links (6.3's swiftbuild
    didn't), 244 s, one release configuration.
  - Both bundles pass `scripts/smoke-test-artifactbundle.sh` on `swift:6.3` and `swift:6.4`. Both need at most
    glibc 2.35 and link no Swift libraries dynamically.
  - Proposed (S): build the Linux parts with (b), changing the container in `test.yml:156` and
    `release.yml:101-102`, plus CLAUDE.md. No manifest change, and native leaves the release path. The 6.3
    test legs still build the generator from source on 6.3.
- **Decision (nmcc24, 2026-12-18):** (b): build the Linux bundle on `swift:6.4-jammy` with swiftbuild.

## Added during the review

### 19. A fast Linux TSan route with a prebuilt generator
- **Where:** `Package.swift:36` (`buildsGenerator` also drops the test targets), and the `tsan_linux` job
  (`.github/workflows/test.yml:183-186`).
- **What was found:** `swift test --sanitize=thread` also builds the generator and swift-syntax with TSan, and
  the plugin then runs that instrumented generator. On the Mac's arm64 Docker that ran past 26 minutes.
  - With the plugin on a locally built Linux bundle, the TSan build took 42 s and the tests 6 s (swift:6.3,
    arm64): 489 Swift Testing tests in 72 suites passed, with no ThreadSanitizer warnings, and the test binary
    links 137 `__tsan_` symbols.
  - Building the bundle took 8 min 07 s, once per generator change.
  - It needed the runtime test targets declared while `prebuiltGenerator` is set (a one-line change in a
    scratch copy).
- **Decision (nmcc24, 2026-12-18):** an environment variable (e.g. `CUCKOO_TEST_PREBUILT_GENERATOR=<path>`)
  points the runtime tests at a local bundle, with a script around it. CI's TSan job reuses the bundle
  `bundle_linux` builds, so it takes a few minutes instead of 8.5 and waits on `bundle_linux` (S–M).

## Open items

- Xcode 27's new JSON project format (`project.xcproj`): checked on the Mac on 2026-12-18, still untested in CI.
  - The format records the plug-in as a dependency of the test target:
    `{ "kind": "package", "package": "Cuckoo", "product-name": "CuckooPlugin", "product-type": "build-tool-plugin" }`.
  - The plugin runs, and sees `deps=0` for every target, as with the classic format (Medium 2).
  - With an entry named after the test target that lists `sources` from a local package, the mocks generate and
    compile, and `xcodebuild test` passes.
  - `Fixtures/XcodeProject` stays classic (XcodeGen writes `project.pbxproj`), so CI builds only that format.
  - **Decision (nmcc24, 2026-12-18):** no new-format fixture now; nmcc24 will convert the Xcode fixture to the new format
    in the future, not in this round.

## What was checked

- **Linux TSan (decided by nmcc24, 2026-12-18):** a review never skips it. When it can't finish locally, it runs
  another way (a prebuilt generator so only the runtime and tests are instrumented, x86_64 Docker, or CI), and an
  unfinished run is reported as a blocker.
- **Generator:**
  - About 15 probe fixtures in Swift 6 mode and with MainActor default isolation, most also on Linux 6.3: typed
    throws, `sending`, packs, ~Copyable, isolated parameters, `nonisolated(nonsending)`, `@concurrent`, nested
    and same-named types, `#if`, `@available`, `@Observable`, `@preconcurrency`, `@objc optional`, cyclic
    inheritance.
  - Mocks for xcbeautify and swift-argument-parser, and crawls of swift-syntax and TOMLDecoder.
  - The baseline matrix is clean on macOS 6.4.4.
- **Runtime:**
  - Every file in `Source/`.
  - `swift test` in debug and `-c release` on macOS: 505 runtime and 218 generator tests, 0 warnings.
  - macOS TSan: no warnings.
  - The iOS 17.5 suite, plus concurrency probes.
  - Not covered: Linux TSan, which didn't reach the tests within the time limit on arm64 Docker (slow, not hung),
    and tvOS/watchOS.
- **Plugin:**
  - Real SwiftPM consumers, on macOS and Linux 6.3 and 6.4: multi-module, same-named types, C/ObjC targets,
    renamed targets, paths with spaces, product dependencies.
  - XcodeGen projects: a synced folder, a target name with a space, ObjC and mixed frameworks, a package product.
  - Incremental and stale-mock cases.
  - The prebuilt bundle against a consumer pinning swift-syntax 600..<603.
  - `Fixtures/XcodeProject`.
- **CI and release:**
  - Every workflow and script, read in full; the prior CI/release findings are all fixed.
  - The bundle build, merge and smoke test run natively and in `swift:6.3-jammy`.
  - `build-docs.sh`, `check-version.sh` and `release-notes.sh` run.
- **Docs:**
  - CHANGELOG Unreleased against the beta.7 tag: complete.
  - `build-docs.sh`: no warnings; every public symbol documented and curated.
  - Every README and DocC Swift example compiled and run in a consumer package (all pass except item 14).
  - Stale references grepped.
