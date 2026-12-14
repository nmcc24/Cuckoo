# Cuckoo for Swift 6: analysis and roadmap

Status: Phases 0–5 done; Phase 6 (release) in progress, updated 2026-11-20. Started 2026-10-22 on `nmcc24/Cuckoo`, a fork of `Brightify/Cuckoo` at `7cef639` (v2.4.0).

Goal: make Cuckoo (or a successor) fully Swift 6 compliant on Swift 6.2–6.4, able to mock `@MainActor`, global-actor and `Actor` protocols, and broaden what can be mocked. The Swift 6 language mode is the target; the Swift 5 mode compiles but isn't tested.

---

## 1. Where things stand (measured, not guessed)

Toolchain used: Xcode 27.1, Swift 6.4 (`swiftlang-6.4.0.34.1`), macOS 27 SDK.

### 1.1 Existing test suite
- `xcodebuild test -scheme Cuckoo-macOS` passes all **342 tests**, but only with `MACOSX_DEPLOYMENT_TARGET=12.0`. Xcode 27 rejects the project's 10.15 deployment target (minimum is 12.0).
- `swift test` doesn't work. The test target needs the Tuist-generated `CuckooMocks` framework (a pre-build script runs the generator), so only the Tuist workspace can run tests.
- The OCMock bridge tests (`Tests/OCMock`) don't run anywhere: the Tuist project has OCMock and those sources commented out.
- The generator has **one** unit test (`OrderedSetTest`). It has no golden-file or snapshot tests. *(Phase 0 added snapshot tests that `swift test` runs; see Phase 0 status.)*

### 1.2 Swift 6 feature matrix
Run `scripts/swift6-matrix.sh` to reproduce. It generates mocks for each file in `Fixtures/Swift6/` and typechecks the result with `-swift-version 6`.

| Fixture | Errors | Root cause |
|---|---|---|
| 01 `@MainActor protocol` | 4 | Mock conforms to `Cuckoo.Mock`, `HasMockManager` (nonisolated requirements) while inheriting MainActor isolation → `#ConformanceIsolation` |
| 02 `protocol P: Actor` | 12 | Generator always emits `class`; actors need `actor`. Also emits `XStub` as class. **Fixed in Phase 3.** |
| 03 `@MainActor class` | 4 | Same as 01 |
| 04 custom `@globalActor` protocol | 4 | Same as 01 |
| 05 `Sendable` protocol + `@Sendable` closures | 0 | ok (compiles; runtime is not actually thread-safe, see 1.3) |
| 06 `@MainActor` protocol with `nonisolated` member | 8 | Same as 01, plus `nonisolated` is dropped from members |
| 07 `sending` parameter / result | 14 | `sending` copied into tuple and generic positions where it's illegal |
| 08 `isolated (any Actor)?` parameter | 0 | compiles (semantics untested) |
| 09 `nonisolated(nonsending)` / `@concurrent` | 0 | compiles, but the attributes are dropped silently (the crawler only keeps `@available`) |
| 10 per-member `@MainActor` | 0 | compiles, but isolation is dropped from the mock members |
| 11 `some Collection<Int>` parameter | 8 | `some` copied into matcher generic constraints |
| 12 subscript requirement | 4 | Subscripts are not crawled at all |
| 13 `static func` requirement | 4 | Static members are skipped, so the protocol can't be satisfied |
| 14 parameter packs (`each T`) | 58 | Not modeled |
| 15 `~Copyable` + `consuming`/`borrowing` | 48 | Matchers and recorded calls require `Copyable` |
| 16 typed throws | 0 | ok |
| 17 `AsyncSequence<Int, Never>` (protocol marked `@available(macOS 15, iOS 18, …)`) | 0 | ok. Cuckoo copies `@available` onto the mock and the stub. (An earlier version of this fixture lacked the annotation and failed in its own source, not in the mock.) |
| 18 plain protocol | 0 | ok |
| 18 with `-default-isolation MainActor` | 0 | compiles; the mock becomes MainActor-bound implicitly (untested at runtime) |

### 1.3 Runtime concurrency audit (`Source/`)
- `MockManager` is a non-Sendable `class`. Every generated mock is marked `@unchecked Sendable` to silence the compiler. That's the root of failures 01/03/04/06: if the manager were genuinely `Sendable`, mocks could hold it as `nonisolated let`.
- Locking is partial. `stubCalls` appends go through a `DispatchQueue`, but these don't:
  - `stubs.insert` (`createStub`);
  - the stub lookup in `call*Internal`;
  - `verify` reading `stubCalls` and rewriting `unverifiedStubCallsIndexes`;
  - `clearStubs`;
  - the `isSuperclassSpyEnabled` / `isDefaultImplementationEnabled` flags.

  These race under Swift Testing's parallel execution.
- Global mutable state that is shared across tests:
  - `MockManager.fail` (`nonisolated(unsafe) static var`);
  - `DefaultValueRegistry.registeredTypes` (`nonisolated(unsafe) static var`);
  - `preconfiguredManagerThreadLocal`, which is thread-local, not task-local. A task can hop threads, so a manager set this way can be lost or end up on the wrong task.
- Failure reporting calls both `XCTFail` and `Issue.record` whenever both modules can be imported. With the XCTest/Swift Testing interop in Swift 6.4 this risks double-reporting, or reporting into the wrong framework.
- An unstubbed call runs `failAndCrash`, which raises `NSException` and then `fatalError`. That kills the **whole test process**, including every other parallel test (upstream issue #105).
- Rethrowing paths re-throw via `DispatchQueue(label: "No-care?").sync`. It's a workaround with no purpose under typed throws.
- Stub actions are non-`@Sendable` closures stored in a shared object, and recorded arguments are stored without any isolation story.
- `enableSuperclassSpy` / `enableDefaultStubImplementation` (now `enableDefaultImplementation`) guard on `stubCalls.isEmpty` (calls already made), not on stubs, so the error message is misleading.

### 1.4 Generator audit (`Generator/Sources/`)
- **Parser is outdated:** pinned to swift-syntax **601.0.1** (the Swift 6.1 grammar), and the allowed range `600.1.0..<603.0.0` excludes 603 (Swift 6.3) and 604 (Swift 6.4). Upstream #596. *(Fixed in Phase 1: the range is `600.0.0..<605.0.0`, pinned to 604.0.0.)*
- **Attributes are discarded:** only `@available` is kept (`Crawler.attribute(from:)`). Isolation attributes (`@MainActor`, custom global actors, `nonisolated`, `nonisolated(nonsending)`, `@concurrent`), `@objc`, `@_spi` and `@preconcurrency` are all lost.
- **Container kinds are hard-coded:** the templates always emit `class` (`MockTemplate`, `NopImplStubTemplate`).
- **`#if` is ignored:** both branches are parsed, which produces duplicates. Upstream #471.
- **Unknown property types crash:** a stored property whose type can't be inferred hits `fatalError` and aborts the whole run.
- **Documented options that don't work** *(fixed in Phase 0)*:
  - `keepDocumentation` is parsed but never read. The crawler also dropped doc comments on every indented declaration, so mocks never had docs;
  - `StubbingProxyTemplate` uses `method.isThrowing` inside the property loop (dead code).
- **Version mismatch** *(fixed in Phase 0)*: `Version.swift` is stuck at `2.0.10`. The release lane writes it but never commits it, so the `run` script rebuilds the generator on every build. Upstream #601.
- **Not portable to Linux** *(fixed in Phase 0)*: `Glob` uses `glob_t.gl_matchc`, FileKit doesn't compile on Linux, and `OrderedSet` (backed by `NSMutableOrderedSet`) doesn't dedupe there, which repeats imports in generated files. This also blocks working on the generator from Linux.
- **Stencil templates** *(replaced in Phase 5)*: untyped and hard to debug. Signatures are spliced in by string-replacing filters (`genericSafe`, `removeClosureArgumentNames`).
- **Xcode project support:** XcodeProj source discovery doesn't handle `PBXFileSystemSynchronizedRootGroup`, which is the default in Xcode 16+ projects (upstream #524).

### 1.5 Open upstream issues this roadmap absorbs
#601 version mismatch · #599 `unavailable` regression · #596 Swift 6.3 · #594 Swift 6 test targets · #531 Swift 6 features · #513 `@MainActor @Sendable` closures · #457 Actor protocols · #470 `some` + throws · #521 `class func` · #520 typed throws · #524 synchronized groups · #471 compiler flags / `#if` · #576 parent protocol associated types · #560 protocol conformances · #564 mock prefix · #561 `@_spi` · #535 regex array · #447/#376 class-constrained protocols · #362 generic init · #337 `inout` · #304 `Self` · #105 don't crash on unstubbed calls · #277 verify with delay · #556 never-returning async stubs · #34 `inOrder` · #26 Linux.

### 1.6 Landscape (for positioning)
- **Macro-based libraries** (`@Mockable`-style: Kolos65/Mockable, yysskk/swift-mockable, DanielCardonaRojas/swift-mocking) are zero-config and Swift 6 aware. They can only mock declarations you annotate, though, so not third-party protocols or classes, and not inherited class members.
- **Generator-based libraries** (Cuckoo, Mockolo) can mock anything in a source set, including classes. Today Cuckoo is the only one with Mockito-style matchers, spies and default implementations, but it lags on Swift 6.
- **Cuckoo's edge to keep:** whole-source scanning, class mocking with spies, matchers. **Gap to close:** concurrency correctness, modern syntax, parallel-test safety.

---

## 2. Strategy decision

**Recommendation: build "Cuckoo 3" as a new major version in this fork.** Keep the architecture (source generator, Mockito DSL), but rewrite the runtime core and the code-generation layer. Upstream individual fixes to Brightify where they fit 2.x.

Why not a brand-new project?
- The crawler, the inheritance merging, the generics and associated-type handling, and 342 behavioural tests are years of edge-case work.
- What's broken is concentrated in three places: the runtime's isolation model, the attribute/kind handling, and the old parser. All three are replaceable in place.

A brand-new name or repo is still an option at the end of Phase 3 if the API diverges enough. Decision **D1** below.

Breaking changes accepted in 3.0:
- Swift 6 language mode recommended (the mocks compile in the Swift 5 mode too, checked by hand 2026-11-06 with no CI leg; documented as untested, decided 2026-11-08); Swift 6.2 toolchain minimum (needed for `nonisolated(nonsending)` and isolated conformances); tested on 6.2, 6.3 and 6.4.
- Minimum OS: iOS 17, macOS 14, tvOS 17, watchOS 10 (parameter-pack generic types need this runtime). Newer OS and compiler versions unlock extra features on top (§3.4). Decision **D2**.
- SwiftPM only. CocoaPods trunk is moving to read-only, and the `run` script and podspec go away. Decision **D3**.
- The OCMock bridge is removed. Decision **D4** (reversed 2026-11-05).

---

## 3. Target design (3.0)

### 3.1 Runtime
1. **`MockManager` becomes `final class MockManager: Sendable`.** All state lives in a single `Locked<State>`, a small lock wrapper based on `NSLock` (portable to Linux, no OS-version floor; `Synchronization.Mutex` would need iOS 18 / macOS 15).
   - Recorded arguments and stub actions sit in an internal `@unchecked Sendable` box. The boxing is honest: every access is under the lock.
2. **Protocol requirements are `nonisolated`.** The requirements of `Mock`, `HasMockManager`, `StubbingProxy` and `VerificationProxy` become `nonisolated` and `Sendable`-friendly, and mocks store `nonisolated let cuckoo_manager`. This alone fixes the `#ConformanceIsolation` errors for MainActor and global-actor mocks.
3. **Per-test state is task-local.**
   - `@TaskLocal` configuration replaces the global `fail` handler, the global `DefaultValueRegistry` overrides and the thread-local preconfigured manager.
   - A Swift Testing trait sets it per test or suite: `@Suite(.cuckoo(defaultValues: …))`.
4. **Failure routing.** Failures go to `Issue.record` when `Test.current != nil`, otherwise `XCTFail`, never both. Source locations are preserved.
5. **An unstubbed call never takes the process down.** It records an issue, then returns a registered default value, or throws `CuckooError.unstubbedCall` for members that throw `any Error`. It crashes only when no value can be produced. There is no lenient or crash mode (decided 2026-10-24): a lenient mode hides real bugs, "don't care" collaborators are stubbed with `any()` or use `enableDefaultImplementation`, and a crash mode brings back the problem this fixes.
   - Result: tests no longer take down the whole process.
6. **Stub closures match the mock's isolation** (done in Phase 3). The generator picks each stub's closure type, and a `StubSharing` marker decides what `thenReturn` takes:
   - nonisolated, non-`Sendable` mocks (`Confined`): plain closures and any value, as in 2.x;
   - `Sendable` nonisolated mocks (`Shared`): `@Sendable` closures, `Sendable` values;
   - `@MainActor` and global-actor mocks (`Isolated`): `@MainActor @Sendable` (or that actor) closures, which can use the actor's state directly; `thenReturn` takes a `sending` value;
   - actor mocks (`Shared`): `@Sendable` closures that receive `isolated MockX` first, then the call's arguments. The manager hands the arguments to the mock's `invoke` closure rather than letting it capture them (Phase 4 item 2), and actor mocks have no default implementation.
   - Async members get async closures; nonisolated ones are `nonisolated(nonsending)`. The runtime never calls user closures itself: the mock passes an `invoke` closure, formed in its own isolation.
7. **New verification features:**
   - `inOrder { verify(a).x(); verify(b).y() }` and `inOrder(strict: true) { … }` (#34);
   - `await eventually { … }` for async code paths (#277), in place of a `verify(…, within:)` that would need async verification proxies (built, then removed before 3.0.0: see Phase 4 item 4);
   - `verifyNoMoreInteractions(a, b)`;
   - a `Sendable`, typed `ArgumentCaptor`.
8. **New stubbing features:**
   - not `thenNeverReturn()` (#556) or delayed returns (decided 2026-10-29): a `then` closure already does both, e.g. `then { _ in try await Task.sleep(for: .seconds(1)); return 42 }`, and they'd need async-only stub function types in the generator. The Phase 5 docs show the recipes;
   - `thenCallRealImplementation()` for default-implementation mocks;
   - `inout` mutation (#337).
9. **Typed throws end to end.** The `"No-care?"` queue hack goes away. `then` closures use `throws(E)`.
10. **Swift Testing integration:**
    - a `.cuckooMocks` trait that resets the given mocks after each test;
    - `confirmation`-style helpers;
    - `#expect`-quality failure messages that show the closest stub's argument diff.

### 3.2 Generated code shape
| Source declaration | Generated mock |
|---|---|
| `protocol P` | `nonisolated final class MockP: P, nonisolated Cuckoo.ProtocolMock`, `Sendable` exactly when `P` is. Explicit `nonisolated` keeps it independent of the module's default isolation. |
| `@MainActor protocol P` | `@MainActor final class MockP: P, nonisolated Cuckoo.ProtocolMock` with `nonisolated let cuckoo_manager`; proxies `nonisolated` |
| `@SomeGlobalActor protocol P` | same as above with that actor. A generic one's type-erased default implementation and the generic `enableDefaultImplementation` overloads are isolated to it too. |
| `protocol P` in a module with `defaultIsolation = "MainActor"` (Cuckoofile) | as `@MainActor protocol P`; `nonisolated protocol P` stays nonisolated |
| `protocol P: Actor` | `actor MockP: P, Cuckoo.ProtocolMock` with `nonisolated let cuckoo_manager`. Sync requirements are actor-isolated and record synchronously; `enableDefaultImplementation` forwards async requirements only, and a sync one reached that way crashes with a message saying so. |
| `nonisolated func` in an isolated protocol | `nonisolated func` in the mock |
| `@MainActor func` in a plain protocol | member-level `@MainActor` preserved |
| `nonisolated(nonsending)` / `@concurrent` / `sending` / `isolated` | preserved on the mock signature; stripped from matcher, tuple and generic positions |
| `@MainActor class C` | `@MainActor class MockC: C, Cuckoo.ClassMock` |
| `some P` parameter | mock keeps `some P`; proxies take `M: Matchable` with `MatchedType == any P` |
| `each T` parameter packs | recorded as one `Cuckoo.ParameterPack` (its values as `[Any]`), matched with `any()`, `equal(to:)` or a closure; a class's pack methods aren't mocked, because Swift can't override them |
| `~Copyable` / `consuming` / `borrowing` | a `~Copyable` argument is recorded as a `Cuckoo.NoncopyableArgument` placeholder, matched with `any()`, and `then` borrows the argument itself (a generic `T: ~Copyable` one stays the placeholder); the member can't forward to a superclass or default implementation. Copyable arguments keep full matching whatever their ownership specifier. `~Copyable` return values and properties are unsupported. |
| `subscript` | `subscript` mocks with `stub.subscript(key).get/.set` and verify equivalents |
| `static` / `class` members | supported through a per-type static manager that is task-local and reset per test (#521) |
| `@available`, `#if` | availability propagated to every generated member; `#if` mirrored into the output, not evaluated |

### 3.3 Generator
- Move to swift-syntax `600.0.0..<605.0.0` and follow pointfree's "flexible dependence" guidance. Use the SwiftPM swift-syntax prebuilts to cut build time.
- **Replace Stencil with typed codegen:** SwiftSyntaxBuilder, or a small typed `CodeWriter` over the token model. That gives compile-time-checked templates, `swift-format`-clean output, and drops the Stencil/PathKit dependencies.
- **Model isolation explicitly:** `Isolation = .nonisolated | .mainActor | .globalActor(String) | .actorInstance` on containers and members, plus `kind = .class | .actor`.
- **Attribute pass-through allow-list:**
  - isolation attributes;
  - `@preconcurrency`;
  - `@_spi(X)` (#561);
  - `@objc` / `@objcMembers` (when NSObject-based);
  - `@available`, including `unavailable` handling (#599).
- **Diagnostics instead of crashes:**
  - Unsupported constructs produce a structured warning (`file:line: warning: cuckoo: …`) that SwiftPM and Xcode surface, and the member is skipped or emitted as `fatalError` with a `#warning`.
  - `fatalError` disappears from the crawler.
- **Small fixes:**
  - `keepDocumentation` actually works;
  - `mockPrefix` / `mockSuffix` options (#564);
  - `regex` accepts an array (#535);
  - `class`-constrained protocols (#447/#376);
  - `Self` (#304), generic init (#362), parent protocol associated types (#576);
  - conformances respected (#560).
- **Xcode projects:** XcodeProj is dropped (decided 2026-10-25): the Cuckoofile `xcodeproj` option is gone, and the build plugins will hand the generator the target's exact file list, which also covers `PBXFileSystemSynchronizedRootGroup` (#524).
- **Linux:** make the generator build there (`gl_pathc` instead of `gl_matchc`, `FileManager`-based globbing).
- **Mock dependency types by module name:** let a Cuckoofile entry say `dependencies = ["Alamofire"]` (or `sources = ["@Alamofire/**"]`). The build plugin resolves the module's source files from the SwiftPM or Xcode package graph, so nobody has to hard-code `.build/checkouts` or DerivedData paths. Only protocols and `open` classes from another module can be mocked, because Swift forbids subclassing `public` non-`open` classes across modules.
- **Mocks from `.swiftinterface` files:** parse the textual interfaces of binary `.xcframework`s, so closed-source Swift SDKs can be mocked too (protocols and `open` classes). Swift interfaces are ordinary Swift syntax, so the existing crawler mostly applies.
- **Distribution:** ship the generator as a prebuilt `artifactbundle` `binaryTarget`, so consumers stop compiling swift-syntax. Fix `Version.swift` (#601) by generating it at build time from a single source of truth.
- **Performance:** cache crawl results by file content hash in the plugin work directory, and emit one file per input when requested.

### 3.4 Capability tiers (newer Swift and OS versions unlock more)
The baseline must be complete on its own. Newer tiers only **add** APIs or faster paths; they never change behaviour, so a test means the same thing on every tier.

**Compiler tiers (the Swift version that builds the tests).**
- The runtime guards newer language features with `#if compiler(>=6.3)` / `#if compiler(>=6.4)`. Example: Swift 6.4's `~Sendable` marker for types that must never cross threads, such as recorded-call buffers.
- The generator emits syntax the consumer's compiler understands. The build plugin passes the toolchain version in, or the generated code wraps newer syntax in `#if compiler(>=…)`.
- Mocks for source that uses 6.3/6.4-only syntax work automatically, because that source only builds on those compilers anyway.

**Runtime/OS tiers (the OS the tests run on).**
- Extra runtime APIs are marked `@available(iOS 18, macOS 15, tvOS 18, watchOS 11, *)` or newer, for example:
  - typed storage for non-copyable (`~Copyable`) arguments;
  - `Mutex`-based internals where they measurably help;
  - Swift 6.2-runtime (iOS 26) helpers for isolated conformances.
  - typed-throws `then` closures: a typed-throws function type used as a generic argument needs the iOS 18 / macOS 15 / tvOS 18 / watchOS 11 runtime. At the D2 baseline the stub's closure type throws untyped errors and the mock narrows them back to the member's error type (Phase 3). With a higher minimum, or for mocks of declarations already available only there, the closure type could keep `throws(E)`, so the compiler checks the error type a stub throws. To consider if D2 rises.
- Generated mocks inherit the `@available` of the declaration they mock (already true today; fixture 17). A mock for an iOS 18-only protocol can therefore use iOS 18-only runtime helpers without extra checks.
- If a mocked declaration needs a feature above its availability, the generator falls back to the baseline form, such as `any()`-only matching for that parameter, and emits a diagnostic saying which OS unlocks the full form.

**Testing.**
- CI runs the suite at the lowest tier (iOS 17 / macOS 14 deployment target) and the highest (newest OS and toolchain).
- Fixtures cover each tier boundary.
- Whether iOS 17 simulator runtimes are available on the CI image needs checking. If they aren't, cover the lowest tier by building with that deployment target and running tests on the newest simulator.

### 3.5 ~~Optional macro front-end (Phase 5)~~
- **Dropped (decided 2026-11-08, nmcc24).** A `@Mockable` attached macro reusing the same token model and code writer was built and worked (Phase 5 item 5), but with the prebuilt generator and `--sources-list` the build plugin no longer has the limits that made a macro attractive. The build plugin is Cuckoo 3's one way to get mocks.

---

## 4. Phased plan

Legend: ☁️ can be done entirely in a Linux cloud session (code plus Linux build/tests); 🍎 needs macOS, so it's validated through GitHub Actions on the fork (push a branch, read CI).

**Sizes are relative, not durations.** An earlier draft gave week estimates that weren't based on anything.
- **S:** isolated changes that existing tests or snapshots fully check.
- **M:** touches the generator's model across many templates; snapshot output changes widely and needs review.
- **L:** rewrites a core piece (runtime or codegen), or adds many features that each need fixtures. Regressions show up in the 342 runtime tests or on specific toolchains, so it takes several CI and review rounds.

What makes a phase big:
- **Phase 1:** the attribute/specifier model touches every template.
- **Phase 2:** a runtime rewrite that must keep the 342 tests green on every image.
- **Phase 3:** new container kinds (actors) and isolation-aware proxies.
- **Phase 4:** many independent features, each with fixtures.
- **Phase 5:** replacing Stencil, plus release tooling.

**Phase 0 actuals, for calibration:**
- **First pass:** the first Phase 0 commit landed at 2026-10-22 10:19 UTC, and every CI job was green at 11:05 UTC, about 45 minutes. Most of it was spent waiting on the macOS runner queue.
- **Review rounds:** two rounds over the next day (xcode-27 runners, a job per macOS image, both 6.4 build systems, syncing `master` with upstream) took most of the remaining elapsed time.
- **CI runs:** 15 on the branch, 10 of them cancelled by follow-up pushes.

Elapsed time is driven by review rounds and the macOS runner queue more than by writing code.

### Phase 0: Foundations and dev loop (S)
1. ☁️ Make the generator build and run on Linux (Glob fix; check FileKit, XcodeProj and TOMLKit on Linux; add `#if canImport(Darwin)` where needed).
2. ☁️ Make the runtime `Cuckoo` target build on Linux (XCTest/Testing imports, `NSException` already guarded).
3. ☁️ Golden-file test harness for the generator: `Generator/Tests/Snapshots/*.swift`, with input fixtures → expected mock output, run by `swift test --filter CuckooGeneratorTests`. Seed it with `Fixtures/Swift6/`.
4. ☁️ Add `scripts/swift6-matrix.sh` to CI (already in the repo). On Linux it typechecks against the Linux-built runtime.
5. 🍎 CI matrix:
   - Linux (Swift 6.2/6.3/6.4 containers): generator tests and matrix;
   - macOS on the newest available Xcode: Tuist test schemes;
   - raise the Tuist deployment targets to the D2 minimums.
6. ☁️ Fix the version-bump bug (#601) and the dead `keepDocumentation` / template code.

Exit criteria: CI is green on Linux and macOS; a cloud session can change the generator and see snapshot and matrix results without a Mac.

**Status (2026-10-22): all six items done.**
- Linux: the generator and the runtime build on Swift 6.2, 6.3 and 6.4. FileKit was replaced by a small Foundation `Path`/`TextFile`, Glob reads `gl_pathc`, and `OrderedSet` is now a pure-Swift value type.
- `swift test` runs `CuckooGeneratorTests` (Generator/Tests):
  - one snapshot per `Fixtures/Swift6` file;
  - a snapshot of the runtime test sources (mirroring the `Cuckoo` module in `Cuckoofile.toml`);
  - a documentation snapshot and a version check.

  Re-record with `CUCKOO_RECORD_SNAPSHOTS=1 swift test`. The SwiftPM `CuckooTests` target was removed because it never built; Tuist still runs those tests.
- `scripts/swift6-matrix.sh` reads `Fixtures/Swift6/expected-failures.txt`. It fails on a new failure, or on a listed fixture that now passes. `SWIFT_BUILD_FLAGS` passes a build system to `swift build` (`--build-system native` or `--build-system swiftbuild`).
- CI (`.github/workflows/test.yml`):
  - Linux jobs in `swift:6.2`/`6.3`/`6.4` containers;
  - macOS generator jobs on each runner image;
  - the existing Tuist jobs, now at the D2 deployment targets;
  - `workflow_dispatch`.
- **Toolchain coverage.** Each macOS job (generator, Tuist macOS tests, Tuist iOS tests) runs on `macos-26` (Xcode 26.6, Swift 6.3.3) and `xcode-27` (macOS 27, Xcode 27, Swift 6.4). Each uses the image's default Xcode and prints it as an annotation.
  - `macos-15` was tried and dropped: its default is Xcode 16.4 / Swift 6.1.2, below the 6.2 minimum, and fixture 09 (`nonisolated(nonsending)`) can't compile there.
  - Swift 6.2 is therefore covered on Linux only. `xcode-27` is selected by Xcode label, not a `macos-NN` label; GitHub made it generally available on 2026-10-15. The iOS jobs use whichever iPhone simulator the image ships.
- **Build systems.** Swift 6.4 builds with `swiftbuild` by default, while 6.2 and 6.3 use `native`. Linux tests 6.4 with `swiftbuild` only, because SwiftPM 6.4 deprecates `native`, which stays covered on 6.2 and 6.3. On macOS, each image runs only its default build system (`native` on `macos-26`, `swiftbuild` on `xcode-27`), because macOS runners queue far longer than Linux ones.
- **Merge gate.** A final `CI passed` job depends on every other job and fails if any of them failed, was cancelled or was skipped. `master`'s ruleset requires only that check, so matrix changes don't need ruleset edits. The ruleset also requires a PR and an up-to-date branch, and blocks force-pushes and deletion.

### Phase 1: Parser and syntax modernization (M)
1. ☁️ swift-syntax range `600.0.0..<605.0.0`, CI-tested at both ends. Replace deprecated API uses.
   - The floor stays low on purpose. SwiftPM resolves one swift-syntax version per dependency graph, so a narrow range would conflict with macro packages that pin an older release. (`600.1.0` was never released; the 600 line ends at 600.0.1.)
   - The risky combination is a Swift 6.2+ toolchain with swift-syntax 600/601, whose parser predates 6.2 syntax such as `nonisolated(nonsending)` and `@concurrent`. CI tests exactly that pairing. Code that needs a newer swift-syntax API goes behind `#if canImport(SwiftSyntax602)` (or the matching marker module).
   - **Done:** `Package.resolved` pins 604.0.0. A Linux Swift 6.2 job pins 600.0.0, and its snapshots match 604's output, including fixture 09. There were no deprecated swift-syntax APIs to replace at 604.
2. ☁️ Attribute and specifier model:
   - isolation, `sending`, `isolated`, `nonisolated(nonsending)`, `@concurrent`, `consuming`, `borrowing`, `inout`, `some`;
   - strip correctly from matcher, tuple and generic positions (fixtures 07, 09, 10, 11).
   - **Done so far:**
     - Types in generic positions (stubbing and verification proxies, matcher tuples, the stub's default value) drop `sending`, `borrowing`, `consuming`, `inout` and `isolated`, and `some P` becomes `any P`. Fixtures 07 and 11 compile.
     - The mock records an opaque argument as `any P`, so stubs and verifications match it.
     - A `sending` argument is forwarded to the default implementation or superclass through `Cuckoo.__SendingArgument`, a documented `@unchecked Sendable` box: the mock keeps the argument for verification, so it can't stay disconnected.
     - `scripts/swift6-matrix.sh` compiles to SIL instead of only typechecking, so region-isolation errors count. That exposed fixture 08: its async `defaultCall` closure is isolated to the `isolated` parameter and is sent to `MockManager`'s `@concurrent` `call`. It's an expected failure until Phase 2 makes the runtime's async calls run on the caller's isolation (`nonisolated(nonsending)`).
   - **Left for Phase 3 item 3:** member-level isolation is still dropped from mock members. Fixture 09's mock loses `nonisolated(nonsending)` and `@concurrent`, and fixture 10's loses `@MainActor`. The mocks compile, but they don't keep the protocol's isolation. Modelling isolation (`Isolation` in §3.3) belongs with the code that emits it.
3. ☁️ Mirror `#if` into the output (#471). Fix `@available(..., unavailable)` handling (#599); container-level availability already propagates (fixture 17).
   - **Done:**
     - Members inside `#if`/`#elseif`/`#else`, nested too, are wrapped in the same condition everywhere they're generated: the mock, both proxies, the no-op stub and the type-erasing default implementation caller (fixture 20). A whole type inside `#if` gets its mock and stubs in the same condition, nested types carry their enclosing types' conditions, and an import inside `#if` keeps its condition (fixture 20, done in Phase 2 item 0).
     - `@available(*, unavailable)` members aren't mocked, because they can't be overridden. Platform unavailability with a `message:` is recognised, `macCatalyst` maps to `targetEnvironment(macCatalyst)`, and app-extension platforms are skipped. The platform `#if` now also covers the mock body and the verification proxy's properties (fixture 19).
4. ☁️ Replace the crawler's `fatalError`s with diagnostics.
   - **Done:** a property whose type can't be inferred is skipped, with a `file:line:column: warning: cuckoo: …` diagnostic on standard error. `TypeGuesser` no longer turns function calls or literals into bogus types. `var x, y: Int` no longer crashes, and bare `Array`/`Dictionary` types are kept as written. `CrawlerDiagnosticsTests` covers these. The remaining `fatalError`s are internal invariants (a member without a parent), not input problems.

Exit criteria: fixtures 07, 09, 10 and 11 compile, with snapshot tests for each.

### Phase 2: Concurrency-correct runtime (L)
0. ☁️ **Run the runtime test suite with SwiftPM, keeping Tuist in parallel.** Do this first, so the runtime rewrite has a regression suite that runs on Linux.
   - **Done:** `swift test` runs the suite on Linux (341 XCTest tests; the NSObjectProtocol one is Apple-only) and macOS (342), with mocks from `CuckooPluginModular`. CI also runs it on the iOS simulator through `xcodebuild`. Tuist and SwiftPM report the same counts. The generator now mirrors `#if` around whole types and imports, which the SwiftUI and Objective-C fixtures needed on Linux. A shared `CuckooTests` scheme builds only the runtime side for the simulator (`Cuckoo-Package` also builds the generator, and XcodeProj doesn't build for tvOS or watchOS), and CI runs it on the iOS simulator and builds it for tvOS and watchOS (build-only: the runtime is plain Swift, so what can break there is compile-time).
   - **Layout:** a plain target holding `Tests/Swift/Source`, and a test target that depends on it and on `Cuckoo`. `CuckooPluginSingleFile` generates the mocks, the same way users consume Cuckoo. This also gives the build plugin CI coverage, which it doesn't have today.
   - **Runs:** `swift test` on Linux, and `xcodebuild test` on the package per platform (macOS and the iOS/tvOS/watchOS simulators) in CI.
   - **Keep the Tuist schemes running alongside.** Compare test counts and results between the two setups until they agree on every image. Only then decide whether to remove Tuist, mise, `build_generator` and the generated workspace.
   - **Watch for:**
     - plugin output differing from the `Cuckoofile.toml` run (`exclude`, `testableImports`);
     - runtime tests that assume Apple-only behaviour (the `NSException` path in `failAndCrash`), which need `#if` guards or stay macOS-only.
   - **OCMock bridge tests:** never re-enabled; the bridge was removed (D4, reversed 2026-11-05).
1. ☁️ `Sendable` `MockManager` with `Locked<State>`, `nonisolated` protocol requirements, honest `Sendable` mocks (drop `@unchecked`).
   - **Done:** `MockManager` is a checked `Sendable` final class whose state sits in one `Locked<State>`; user code (matchers, stub implementations, superclass and default calls) runs outside the lock. Its async calls are `nonisolated(nonsending)`, so a global-actor mock's autoclosures stay on the caller's actor. Mocks keep the default implementation in a `Cuckoo.DefaultImplementation` `let`, and `enableDefaultImplementation` is `nonisolated`. Mocks and nop stubs are `final` and drop `@unchecked Sendable`: a mock is `Sendable` exactly when the mocked type is. Fixtures 01, 03, 04, 06 and 08 now compile.
   - **Documented exceptions:** `__SendingArgument` (forwards `sending` values, now results too), and the type-erased default implementation of generic protocols, whose closures read the stub through an `UnsafeMutablePointer` (Phase 5 item 8).
2. ☁️ TaskLocal configuration, the Swift Testing trait, failure routing, and the unstubbed-call policy.
   - **Done:** `CuckooConfiguration` is a `@TaskLocal` holding default values and an optional failure handler; it replaces `MockManager.fail`. The `.cuckoo(defaultValues:failureHandler:)` trait sets it per test or suite. An unstubbed call records a failure, then throws `CuckooError.unstubbedCall` or returns a default value; an unfinished stub (no `then…` yet) is reported the same way and skipped, so a call racing a stub's registration falls back to an older stub. `createMock` hands its manager over through a task-local instead of a thread-local. `DefaultValueRegistry` takes only `Sendable` values, behind the lock box.
3. ☁️ Stress tests: 1,000 concurrent calls, stubs and verifications on one mock, run under TSan in CI (🍎 for TSan on Apple platforms; ☁️ TSan on Linux).
   - **Done (Linux):** `ConcurrencyStressTest.swift` runs 1,000 concurrent calls, stubs, verifications and clears on one mock, and checks that queued answers go to exactly one call each. A Linux CI job runs the runtime tests with `--sanitize=thread`; it's clean. TSan on Apple platforms isn't in CI yet, to keep the macOS job count low.
4. 🍎 Run the existing 342 tests under the new runtime and fix the regressions.
   - **Done:** with items 1 and 2 in, the suite passes unchanged except `testThreadSafety`, which now uses a mock of a `Sendable` protocol: 342/342 through Tuist on macOS and the iOS simulator and through `swift test` on macOS, 341 on Linux (the NSObjectProtocol test is Apple-only).
5. ✅ Optional-property stubbing no longer constrains `Self`: `ToBeStubbedOptionalProperty` declares a `WrappedType` associated type, which cleared the "will be an error in a future Swift language mode" warning without changing call sites.
6. ☁️ Zero warnings: once our own targets build without warnings, CI treats warnings in them as errors (dependencies excluded).
   - **Done:** `Package.swift` (tools version 6.2) gives our targets `.treatAllWarnings(as: .error)`, and both Tuist projects set `SWIFT_TREAT_WARNINGS_AS_ERRORS`. SwiftPM ignores the setting in packages fetched by URL, so projects that depend on Cuckoo aren't affected; a local path dependency is.

Exit criteria: no `nonisolated(unsafe)` or `@unchecked Sendable` left in `Source/` except the documented lock box; TSan clean; all legacy tests green.

### Phase 3: Isolation-aware code generation (L)
1. ☁️ `@MainActor` and global-actor protocols and classes (fixtures 01, 03, 04, 06), with isolation-matching stubbing and verification proxies.
2. ☁️ `Actor` protocols, generating `actor` mocks and stubs (fixture 02, #457).
3. ☁️ Member-level isolation and `nonisolated` pass-through.
4. ☁️ The `-default-isolation MainActor` mode: generate explicit `nonisolated` where needed so mocks stay usable from nonisolated tests, and add a fixture variant for it.
5. 🍎 Behavioural tests in the Tuist suite: stubbing, verifying and spying on MainActor and actor mocks from Swift Testing and XCTest.

Exit criteria: fixtures 01–06 typecheck and have behavioural tests; also typecheck in default-MainActor mode.

**Status (2026-10-25): items 1–5 done.** The Tuist macOS and iOS schemes, `swift test` on macOS and the package on the iOS simulator pass with 345 runtime XCTest tests, 69 Swift Testing tests and no warnings.
- **Items 1 and 3:** stub closures carry the mock's isolation (§3.1 item 6). The crawler records global actors (any `@globalActor` declared in the scanned files, plus `MainActor`), member-level `@MainActor`/`nonisolated`, and `nonisolated(nonsending)`/`@concurrent`, and the mocks keep them.
- **Item 2:** `Actor` protocols get `actor` mocks and stubs. Fixture 02 compiles and left the expected-failures list.
- **Item 4:** the generator states isolation wherever the module default would otherwise decide it (mocks and stubs of protocols without isolation, the proxies, the type-erased default implementation, the conformance to the Cuckoo protocols). CI runs the matrix with `-default-isolation MainActor` too, against `Fixtures/Swift6/expected-failures-default-mainactor.txt`. Two known gaps there:
  - a subclass of a class that relies on its implicit `init` doesn't compile in that mode, with or without Cuckoo (`class Base {}; final class Sub: Base {}`, Swift 6.2–6.4), so class mocks of such classes fail (fixtures 07, 19, 20, 21);
  - the type-erased default implementation of a generic protocol (fixtures 05, 27 and 28) was nonisolated, but the module's default makes the protocol MainActor-isolated, which the generator can't see. **Fixed in Phase 4 (c):** a module's `defaultIsolation = "MainActor"` option gives its unannotated protocols and classes that isolation, and the wrapper of a global-actor protocol is isolated to that actor (this was also broken for an explicit `@MainActor` generic protocol, fixture 29). The matrix script sets the option in that mode.
- **Item 5:** `Tests/Swift/IsolationTest.swift` (Swift Testing) and `IsolationXCTest.swift` stub, verify and spy on MainActor, global-actor, actor and `Sendable` mocks, including from concurrent tasks. They run in `swift test` and in the Tuist schemes.
- **API change:** stub function types gained two generic parameters (closure type and sharing), so code that names one to pick an overload writes `as ClassStubNoReturnFunction<(Int?, String), _, _>`.
- **Typed throws:** the closure type throws untyped errors, and the mock narrows them back to the member's error type, because a typed-throws function type as a generic argument needs the iOS 18 / macOS 15 runtime (§3.4).

### Phase 3.5: Swift 7 readiness (M)
Projects can already turn on the upcoming features that the Swift 7 language mode makes the default, and generated mocks compile in the user's module with the user's settings. Done before Phase 4, so every new template is checked against them from the start.
1. ☁️ Our own targets adopt the features that only change what compiles: `ExistentialAny`, `MemberImportVisibility`, `InternalImportsByDefault` and `ImmutableWeakCaptures` (Package.swift and both Tuist projects).
2. ☁️ Mocks compile under every feature:
   - untyped throws are spelled `any Swift.Error`, and nop stubs keep `async`/`throws` on getters;
   - an output that holds a public mock imports Cuckoo, the testable imports and the sources' public imports with `public import`; others keep plain imports, because an unused public import is a warning;
   - an async method's non-escaping closures are made escaping in local functions, `nonisolated(nonsending)` for nonisolated members, instead of closures, which run concurrently under `NonisolatedNonsendingByDefault` ("sending 'self' risks causing data races");
   - Swift 6.2 treats an async local function as `@concurrent` under that feature, so the type-erased default implementation's `openExistential` has a `nonisolated(nonsending)` copy behind `#if compiler(<6.3) && hasFeature(NonisolatedNonsendingByDefault)` (fixture 07). **Remove it when Swift 6.2 support ends.**
3. ☁️ CI job `swift7_linux` (Swift 6.2 and 6.4): `swift test` with every feature on (`CUCKOO_UPCOMING_FEATURES`), and the fixture matrix with every feature on and as a new Xcode 26 project (default MainActor isolation plus `InferIsolatedConformances` and `NonisolatedNonsendingByDefault`). Both configurations fail exactly where `generator_linux` does, so they share its expected-failure lists.

Not covered: the runtime suite under default MainActor isolation. Its test sources and XCTest cases subclass classes that rely on an implicit `init`, which that mode rejects with or without Cuckoo (Phase 3 item 4). The fixture matrix covers the mocks in that mode.

Exit criteria: `swift7_linux` is green, with no expected failures beyond the ones `generator_linux` has.

**Status (2026-10-25):** done, merged in https://github.com/nmcc24/Cuckoo/pull/15. Phase 4 must pass all three configurations.

### Phase 4: Coverage expansion (L)
API decisions for items 1–3 (2026-10-25):
- subscripts mirror properties: `stub[key].get`, `stub[key].set(value)`, `verify(mock)[key].get()`;
- static members are stubbed in a task-local registry, so parallel tests don't see each other's stubs;
- a parameter pack is matched as one value (`any()` or a closure over the whole pack);
- a `~Copyable` argument is recorded as a placeholder at first (option A, decided 2026-10-26), then is borrowed into `then` closures (item 3b, last; arguments only, decided 2026-11-02);
- an `inout` parameter's `then` closure can write back to the caller.

PRs, in order: subscripts (with an opaque-parameter test), statics, then one each for packs, `~Copyable` and `inout`, then the small items of 3 together, then items 4 and 5, and 3b last, because item 4 reshapes the same `MockManager` generics.

1. ☁️ Subscripts (12) and static/class members (13, Brightify/Cuckoo#521).
   - **Subscripts: done** (https://github.com/nmcc24/Cuckoo/pull/16). A subscript's accessors are recorded as `subscript(…) -> T#get` and `#set`, like a property's. The proxies get a generic subscript that returns a small generated struct with `get` and `set(_:)`, built on the method stub types, so every isolation, effect and class/protocol variant comes for free. Static subscripts came with the static members.
   - **Static and class members: done** (https://github.com/nmcc24/Cuckoo/pull/17).
     - A protocol's `static` requirements and a class's `class` members are mocked. A class's `static` members are final and stay unmocked.
     - Their stubs and calls live in a task-local `StaticStubs` registry, one manager per mock type. The `.cuckoo()` trait starts a fresh registry for each test and each parameterized case, and `withStaticStubs { }` starts one for any other scope, such as an XCTest method. Outside a scope, a static member records a failure that names the fix.
     - Tests use `stub(MockX.self)`, `verify(MockX.self)`, `reset(MockX.self)` and `verifyNoMoreInteractions(MockX.self)`.
     - In the proxies' stub types, `Self` is the mock, so `static func make() -> Self` can be stubbed.
2. ☁️ Opaque parameters (11, Brightify/Cuckoo#470), parameter packs (14) and `~Copyable` parameters (15).
   - Opaque parameters already work: the generator records `some P` as `any P`. The subscripts PR adds a runtime test.
   - **Parameter packs: done** (https://github.com/nmcc24/Cuckoo/pull/18).
     - A pack argument is recorded as one `Cuckoo.ParameterPack`, whose `values` are the pack's values as `[Any]`. Tests match it with `any()`, `equal(to: 1, "a")` for `Equatable` values, or a `ParameterMatcher` closure, and a `then` closure receives the `ParameterPack`.
     - The proxies leave out a pack that Swift couldn't infer from their signature. A stubbing proxy keeps a pack that the return type uses, so `when(stub.combine(any())).thenReturn((1, "a"))` infers it from the stubbed value.
     - A class's methods with a pack aren't mocked and keep the real implementation, because Swift can't override them (Swift 6.2–6.4 report that the override overrides nothing). Protocols are unaffected.
     - Swift 6.2 rejected a non-Sendable argument to a synchronous actor-mock method ("sending ... risks causing data races"), and a `ParameterPack` is never Sendable; 6.3 accepts both. This predated packs (fixture 22). **Fixed** in https://github.com/nmcc24/Cuckoo/pull/19 (decided 2026-10-26, scope option 2): `MockManager` hands the recorded arguments to `invoke`, so no mock's `then` closure captures them, on every Swift version. The one-argument `invoke` is gone, and the 6.2 expected-failure list with it.
     - Actor mocks have no default implementation (decided 2026-10-26). Forwarding a non-Sendable argument to another actor is a data race on every Swift version, so the async forward Phase 3 added didn't compile for such members. `enableDefaultImplementation` on an actor mock reports a failure and leaves the setting off, as static members do.
     - A pack is matched with the usual `any()` and with an `equal(to:)` overload that takes a pack (decided 2026-10-26), replacing the first PR's `anyPack()` and `equal(toPack:)`. Swift prefers the non-pack overload whenever both fit, so `equal(to: 5)` for an `Int` parameter is unchanged.
   - **`~Copyable` parameters (option A): done** (https://github.com/nmcc24/Cuckoo/pull/21).
     - A `~Copyable` argument is recorded as a `Cuckoo.NoncopyableArgument`, which names its type. Tests match it with `any()`, other arguments of the same call keep their usual matchers, and a `then` closure receives the placeholder.
     - The generator treats a parameter as `~Copyable` when its type, alone or optional, is a struct or enum the module declares `~Copyable`, or a generic parameter declared `T: ~Copyable` (or `where T: ~Copyable`). A pre-pass over every source file collects those types, as it does global actors. Copyable `borrowing` and `consuming` parameters, and closures taking a `~Copyable` value, keep full matching.
     - The mock can't forward such a call to the superclass or a default implementation, because the forward is a closure, which can't capture the argument. Reaching it stops the test with a message saying to stub the member.
     - `~Copyable` return values and properties stay unsupported; item 3b covers arguments only and leaves them to a later design.
3. ☁️ `inout` stubbing (Brightify/Cuckoo#337), `Self` (Brightify/Cuckoo#304), generic init (Brightify/Cuckoo#362), class-constrained protocols (Brightify/Cuckoo#447, Brightify/Cuckoo#376), parent associated types (Brightify/Cuckoo#576).
   - **`inout` stubbing: done** (https://github.com/nmcc24/Cuckoo/pull/24).
     - A `then` closure takes an `inout` parameter as `inout`, and whatever it writes reaches the caller once the call returns, also when the closure throws. Protocol, class and actor mocks, sync and async, throwing and typed-throwing members all write back.
     - The recorded arguments and the matchers see the value the caller passed in, so `verify` checks the original value, not the written-back one.
     - Source break: a `then` closure written with an explicit non-`inout` parameter type, such as `{ (value: Int) in … }`, no longer compiles and needs `inout Int`. Closures that let Swift infer the type are unaffected. Goes in the Phase 5 migration guide.
     - Along the way, a type whose attributes are all stripped (`inout`, `sending`, `@escaping`) prints without a stray leading space, which only changes whitespace in the generated mocks.
   - The rest of item 3 ships as three PRs, because only generic init already worked (probe, 2026-10-29): generic init with class-bound protocols, then `Self`, then parent associated types.
   - ✅ **Generic init and class-bound protocols** (https://github.com/nmcc24/Cuckoo/pull/25).
     - Generic initializers already worked; fixture 24 and runtime tests now cover them.
     - A protocol that requires a class declared in the sources, as `protocol P: Base` or `where Self: Base`, directly or through another protocol, gets a mock and stub that subclass `Base`. `Base`'s own members keep their real implementation, and the mock takes `Base`'s isolation instead of being `nonisolated`. The `NSObjectProtocol` → `NSObject` path is now the same mechanism. `AnyObject` protocols already worked.
     - `where Self: X` now counts as `: X` everywhere, so `where Self: Sendable` and `where Self: Actor` are seen too.
     - A class from another module (`protocol P: UIView`) isn't recognised, because the generator can't tell it from a protocol; its mock still doesn't compile.
   - ✅ **`Self` in parameters and nested types** (https://github.com/nmcc24/Cuckoo/pull/26).
     - A protocol's mock and stub are `final` classes, which can write `Self` only as a result. Where a member names `Self`, each declares `typealias __CuckooSelf` to itself and the member names that instead, so `Self` works as a parameter, inside `[Self]` or `[String: Self]`, in closures, subscripts and static members. Calls are still recorded, and named in failures, with `Self` as written. Actor protocols' mocks are actors and keep `Self`; class mocks keep it too, since a class can only use it as a result.
     - A member that takes or returns `Self` can't forward to a default implementation, whose `Self` is another type: it stops the test with a message saying to stub it, in protocol and class mocks alike.
   - ✅ **Associated types inherited from a parent protocol** (https://github.com/nmcc24/Cuckoo/pull/27).
     - A child protocol's mock and stub take its parents' associated types as generic parameters, with their constraints, through any depth of inheritance and from several parents.
     - A type the child fixes, as `Parent<Int>` or `where Item == String`, becomes a typealias in the mock and stub instead of a generic parameter. A constraint the child adds, such as `where Item: Hashable`, is carried over.
     - The parent must be declared in the sources, like the class of a class-bound protocol.
   - 3b. ☁️ `~Copyable` arguments borrowed into `then` closures. ✅ https://github.com/nmcc24/Cuckoo/pull/37. Arguments only (decided 2026-11-02, size M); return values get their own design and PR.
     - The stub still records and matches the placeholder, but the mock hands the `then` closure the argument itself, borrowed: the manager calls the closure through a non-escaping `invoke` before the member returns, which may capture a `borrowing` or `consuming` parameter. The closure takes each parameter on its own, as with `inout`, because a tuple can't hold a `~Copyable` value. Protocol, class and actor mocks, sync and async, throwing and typed-throwing members all borrow (Swift 6.2–6.4).
     - A generic `T: ~Copyable` argument stays the placeholder: the proxies leave `T` out, so Swift couldn't infer the closure's type. `inout` `~Copyable` parameters do too.
     - Source break for Phase 5's migration guide: a `then` closure that read the `NoncopyableArgument` placeholder now gets the value. An optional `~Copyable` argument is read with a borrowing `switch`, since `?.` would consume it.
     - Later (own design): `~Copyable` return values and properties. `thenReturn` can't work for them (a stored value can't be handed out twice), so only `then` closures could produce one, and `MockManager`'s generics need `~Copyable` suppression throughout.
4. ☁️ Verification APIs, in four runtime-only PRs (decided 2026-10-29): `eventually` (S), a `Sendable` `ArgumentCaptor` (S), `inOrder` relaxed and strict (M), and failure diagnostics that list the member's actual calls and name the argument that differs (S). `thenNeverReturn` and delayed returns are dropped (§3.1 item 8). What each matcher expected (`expected "Alice"`) needs a description on every matcher (M); it follows only if missed.
   - Later: `inOrder`'s process-wide call counter is a `Locked<Int>`, because `Synchronization.Atomic` needs iOS 18 / macOS 15. Switch to `Atomic` once the floor reaches them.
   - ✅ **`eventually`** (https://github.com/nmcc24/Cuckoo/pull/28). `await eventually(timeout:pollingInterval:) { … }` reruns the block, holding back its failures through the task-local failure handler, until it passes or the timeout (1 s by default) runs out; then it reports the last run's failures, once. It replaces `verify(…, within:)`: `verify`'s generated proxies are synchronous, so waiting inside them would need an async copy of every one. It runs in the caller's isolation and only retries Cuckoo's own failures. Removed before 3.0.0 (nmcc24, 2026-11-20): fire-and-forget work is made awaitable instead, the Swift 6 way, and an XCTest test can fulfil an expectation from a `then` closure; the Cookbook shows both.
   - ✅ **`Sendable` `ArgumentCaptor`** (https://github.com/nmcc24/Cuckoo/pull/29). It's `final`, keeps its values in `Locked`, and is `Sendable` when its values are, so a captor in a stub is safe when several tasks call the mock. A stress test covers it under TSan.
   - ✅ **`inOrder`** (https://github.com/nmcc24/Cuckoo/pull/30). `inOrder { … }` checks that the calls verified in the block happened in that order, across mocks; `inOrder(strict: true)` also fails on any other call to the verified mocks in between. Each `verify` looks only at the calls after the ones the previous one took. Since 2026-11-14 it counts as it does outside the block, as Mockito does: it takes all its matching calls there if its call matcher accepts them all, else the first run of matching calls no other call to the block's verified mocks interrupts; the steps, and a `verifyNoMoreInteractions` inside the block, are checked when it ends. Every recorded call gets a number from one process-wide counter, and the block's progress lives in a task-local.
   - ✅ **Failure diagnostics** (https://github.com/nmcc24/Cuckoo/pull/31). A failed `verify` lists the member's calls, each with the first argument its matcher rejected (`` `labelA:` doesn't match``, or `argument 2` for an unlabelled one), or, when the member wasn't called, every call the mock received. An unmatched call lists the argument each stub of that member rejected, newest first, or says it has no stub. Matching stops at the first rejected argument, as before, so a capturing matcher never sees extra arguments. Labels come from the signature the mock records; no generator change.
5. ☁️ Config options: prefix/suffix, regex array, `@_spi`. ✅ **Done** (https://github.com/nmcc24/Cuckoo/pull/32).
   - `mockPrefix` / `mockSuffix` (Brightify/Cuckoo#564) in a module's `options` name the mocks `<prefix><Type><suffix>`, `Mock` and empty by default. Both empty, non-identifier characters, or a bare `Stub` suffix (the nop stubs' name) are rejected.
   - `regex` (Brightify/Cuckoo#535) takes one pattern or an array; a type is mocked when its name matches any of them.
   - `@_spi(Group)` (Brightify/Cuckoo#561) on a mocked type or member is repeated on the public mock, nop stub and default-implementation copies (the proxies' members are internal, and need none). The testable imports get every group the mocked declarations use, because a testable import doesn't make SPI visible, and a source's own `@_spi` imports keep theirs. Fixture 28 and the runtime `SPITests` cover it.
6. ☁️ Import isolation in single-file output (M). ✅ https://github.com/nmcc24/Cuckoo/pull/33 and https://github.com/nmcc24/Cuckoo/pull/34. A single generated file merges every source file's imports, so a name one import declares (e.g. `SwiftUI.Namespace`) made same-named source types ambiguous in all mocks once they live outside the source module. The runtime tests worked around it with a separate SwiftUI module.
   - The generated file imports each top-level source type by name from its module, e.g. `@testable import enum App.Namespace`, with the access level and `@_spi` groups of the module's own import. A scoped import beats every whole-module import, and mock bodies stay unchanged. Only modules the file imports get them, and only public types without a testable import. A single output file has them once; a directory output, in every file. Types inside `#if` keep the condition.
   - Typealiases (the first plan) break when a module declares a type with its own name (`Foo.Foo`), where `Foo.Bar` resolves to the type; scoped imports don't (Swift 6.2–6.4).
   - The Swift module of each source comes from `sources`, which still takes an array (output as before) or now a table of globs by module, `sources = { App = [...], Core = [...] }`, for blocks mixing modules (decided 2026-10-30). `CuckooPluginModular` passes the module of a dependency's own entry and its directory (`CUCKOO_SOURCE_MODULE`, `CUCKOO_SOURCE_MODULE_DIRECTORY`); a listed file outside the directory belongs to another module and gets no scoped imports, so an entry that compiles today keeps compiling. No inference from `testableImports`.
   - The runtime tests are one module again, with SwiftUI's fixture next to `Namespace`; they also cover a `Unit` type that clashes with Foundation's and a type named `CuckooTestSources`. Generator tests cover the table form, the plugin's module, `#if`, and both output kinds. The fixture matrix compiles each fixture and its mock in one module, so it can't show the clash.
   - Later, once Swift 6.4 is the minimum: module selectors (`App::Namespace`, SE-0491) could qualify names inline instead.
7. ☁️ Generic methods whose return type alone uses a non-primary associated type (`func convert<T>(value: T) -> Output` on `protocol P<Input>`). The type-erased default implementation returns `Any` where `Output` is expected, so the mock doesn't compile.
   - ✅ https://github.com/nmcc24/Cuckoo/pull/36. A generic method can't be stored as a closure, so the default implementation calls it on the existential, which erases the non-primary associated types. Methods whose parameters used one already went through the opened existential, casting between the two types the generic initializer requires to be equal; methods whose return type alone uses one now do too. Finding the type also looks inside arrays, tuples, dictionaries, generic arguments and `Self.X` (it compared whole type names, so `[Output]` and `(Output, T)` were missed), but not inside another type's nested type (`Wrapper.Output`). Fixture 30, a runtime test that forwards to a default implementation, and `ComplexTypeTests` cover it.
   - Found with it: under `defaultIsolation = "MainActor"`, members didn't see their protocol's isolation (the option was applied after crawling), so a MainActor async generic method got Swift 6.2's `nonisolated(nonsending)` local-function workaround and failed fixture 30 on 6.2 with the Xcode 26 defaults. The crawler now applies the option, and global-actor members skip the workaround.
   - Found with it: a mocked method named `wrap` shadowed Cuckoo's `wrap(matchable:mapping:)` in the proxies; the generated matchers now call `Cuckoo.wrap`.
   - Not covered: `Self.Output` in a mocked signature still doesn't compile in the mock, whose associated types are generic parameters (not members). Size S, later.

- ☁️ Default isolation (S, Phase 4 (c)). ✅ https://github.com/nmcc24/Cuckoo/pull/35. `defaultIsolation = "MainActor"` in a module's Cuckoofile `options` mirrors SwiftPM's and Xcode's default-isolation setting, which the generator can't read: protocols and classes that state no isolation become MainActor-isolated, as the compiler makes them. Fixtures 05, 27 and 28 left the default-MainActor expected failures; only the four implicit-`init` subclass fixtures remain there. Generic global-actor protocols (fixture 29) now compile in every mode.

Exit criteria: all 18 matrix fixtures at 0 errors; new fixtures for every item above.

### Phase 5: Codegen rewrite, distribution, docs (L) ✅

Done 2026-11-08. Items 5 and 6 were dropped.

1. ☁️ Replace Stencil with swift-syntax builders (decided 2026-11-02: done last in the roadmap; size L). ✅ https://github.com/nmcc24/Cuckoo/pull/52, the last port, removes Stencil.
   - First PR (S): Stencil's output goes through SwiftParser and `formatted()`, and the snapshots are re-recorded once as a layout-only change (token-identical to before). Then each template is ported to SwiftSyntaxBuilder with no snapshot change.
   - **swift-syntax floor 602.0.0 (decided 2026-11-06).** Parsing the output needs a parser that knows every syntax the mocks use: 600.0.0 splits `nonisolated(nonsending)` when it formats, and the mocks no longer compile. 602.0.0, the Swift 6.2 release, formats identically to 604.0.0. Until the prebuilt generator (item 2), a user whose macro packages pin swift-syntax 600 or 601 can't resolve Cuckoo. 601.0.0 already failed to build the generator before this (its `eachKeyword` deprecation is an error under our settings), unnoticed because CI tests only the two ends. CI pins the first release of every major below the newest (602.0.0 and 603.0.0); 603.0.0 and 603.0.2 were checked by hand first, with identical snapshots.
   - **First PR, done (https://github.com/nmcc24/Cuckoo/pull/45):** `GeneratorHelper.format` parses each file's mocks and lays them out with `formatted()`. Output that doesn't parse fails generation with the line it stopped at, instead of being formatted into something worse. The snapshots are re-recorded once; with all whitespace removed they are identical to before. The formatter puts one-line closures on three lines and normalizes spacing, such as `ServiceStub: Service`.
   - **Template ports, one per PR, zero snapshot change.** Each template becomes a builder in `Generator/Sources/Internal/Builders/` that reads the tokens directly. `Fragment` parses each piece as it's built, so a piece that doesn't parse fails generation naming its declaration; a piece with a `#if` is one member, so no builder opens a block it closes elsewhere. Pieces only need the right lines: `GeneratorHelper.format` indents the file. Builders keep today's blank lines exactly; making them regular is a separate, snapshot-changing PR. SwiftSyntaxBuilder isn't a dependency: its string-literal initializers don't report parse errors, and parsing the pieces with SwiftParser gives the same trees. Add it if a port needs its result builders.
     - The mock template's port escapes the string literals it writes (method names such as `"save(_ p0: String)"`), the way `\(literal:)` would, with a small escaper of our own (`Fragment.literal`, unit-tested with a round trip through the parser): SwiftSyntaxBuilder holds the only ready-made one (decided 2026-11-06).
     - NopImplStub (`NopImplStubBuilder`): done (https://github.com/nmcc24/Cuckoo/pull/47). Generation of the runtime sources is 8% faster than with Stencil.
     - StubbingProxy (`StubbingProxyBuilder`): done (https://github.com/nmcc24/Cuckoo/pull/48), with the blank-line pass's speed fix. Generation of the runtime sources went from 23.3 s to 15.0 s. It writes property and method names with `Fragment.literal`. The tokens give it the stub types as members rather than serialized keys.
     - VerificationProxy (`VerificationProxyBuilder`): done (https://github.com/nmcc24/Cuckoo/pull/49). The template keys and filters only the proxies used are gone.
     - TypeErasure (`TypeErasureBuilder`, the generic protocols' `DefaultImplCaller`): done (https://github.com/nmcc24/Cuckoo/pull/50). Generation of the runtime sources is down to 4.8 s. The initializer's statements under `#if` are one member's body, so no fragment opens a block another closes. A `#if` inside a body keeps the indentation of its lines, which the formatter builds on.
     - The mock's members (`MockMembersBuilder`: properties, initializers, methods and subscripts, with the body that records the call): done (https://github.com/nmcc24/Cuckoo/pull/51). Generation of the runtime sources is down to 2.1 s. A method's `withoutActuallyEscaping` closures or local functions for its non-escaping closure parameters open and close inside its one member. The one snapshot change: those methods were indented with tabs, which the template's filter wrote; they're now indented like the rest.
     - The mock (`MockBuilder`: its declaration, typealiases and default implementation around the other builders' pieces, inside its parent's extension and `#if`): on the branch, with no snapshot change. It removes the last template and Stencil with its dependencies (PathKit, Spectre), the tokens' serialization into template keys, and the generator's `debug` option, which nothing set. Without Stencil's shared environment, files are generated concurrently instead of one at a time on a global actor.
   - No swift-format: swift-syntax's formatter lays the output out. The spike (`NopImplStub` ported both ways) generated byte-identical output on swift-syntax 600.0.0 and 604.0.0, and generation was faster than Stencil (18.4 s vs 20.3 s for the runtime sources).
   - Handled: a fragment that doesn't parse fails generation naming its declaration (`Fragment` throws, unlike `DeclSyntax("…")`); the whole file is formatted once, and every port kept the snapshots of the formatted Stencil output, which shows formatting the pieces together gives the same layout.
2. 🍎 Prebuilt `artifactbundle` for the generator, released by GitHub Actions (replaces fastlane). Plugin consumers no longer compile swift-syntax, and its version can't clash with their macro packages (Brightify/Cuckoo#547). First deferred to 3.1 (decided 2026-11-05), then built right after the Stencil replacement (item 1), so 3.0 ships with it. It's additive: users change nothing.
   - **Done (✅ https://github.com/nmcc24/Cuckoo/pull/53):** `Package.swift` has a `prebuiltGenerator` setting, `nil` on master. `scripts/set-prebuilt-generator.sh` sets it to a remote bundle (the release commit) or a local one, and the plugins then depend on the `CuckooGeneratorBinary` binary target instead of the `CuckooGenerator` executable. `scripts/build-artifactbundle.sh` builds one platform's part and merges the parts into `CuckooGenerator.artifactbundle.zip`; `scripts/smoke-test-artifactbundle.sh` builds a small consumer package whose test stubs and verifies a generated mock, and fails if the build compiled swift-syntax. The `Release` workflow (`workflow_dispatch` on master, with the version the sources hold) builds macOS universal and Linux x86_64 and arm64 parts, zips them once and smoke-tests that zip on macOS and on Linux x86_64 and arm64 with every supported Swift version, tags one commit off master that sets the bundle's URL and checksum, publishes the release with the bundle attached (a pre-release for a suffixed version), then resolves the tag from scratch on macOS and Linux. CI's `bundle_linux` job builds and smoke-tests the Linux bundle on every PR.
   - Without Stencil the Linux x86_64 binary is 70 MB stripped and 25 MB zipped, barely smaller: the generator itself uses Foundation, whose ICU data is most of it. Item 14 moves the generator off the Foundation APIs that link ICU. The macOS universal binary is 22 MB, 5.9 MB zipped.
   - **The release declares no generator dependencies (2026-11-13).** With `prebuiltGenerator` set, `Package.swift` leaves out the `CuckooGenerator` target, its tests, its executable product and the swift-syntax, ArgumentParser and TOMLDecoder dependencies. Until then they stayed in the release's package graph: swift-syntax's range kept a consumer whose macro packages pin swift-syntax below 602 from resolving Cuckoo at all (the 3.0.0-beta.3 review), and SwiftPM checked swift-syntax out and, on macOS, downloaded its 115 MB prebuilt macro support. The smoke test's consumer now also depends on swift-syntax `600.0.0..<602.0.0` and fails unless it resolves a 601 release.
   - **Option B (decided 2026-11-05):** master keeps building from source. A release workflow builds the bundle (macOS universal, Linux x86_64 and arm64 with the static Swift runtime), attaches it to a draft release, then makes one commit off master that adds the `binaryTarget` with its URL and checksum, points the plugins at it, and is the one tagged.
   - Probed (Swift 6.2/6.3): SwiftPM downloads every remote binary target a manifest declares for every consumer, even library-only ones and even behind a disabled trait, so every tag's users download the bundle. Today's Linux x86_64 build is 73 MB stripped, 26 MB gzipped, mostly Foundation's ICU data that Stencil pulls in; dropping Stencil should shrink it a lot.
   - The plugins already find the generator by its name (`context.tool(named: "CuckooGenerator")`), so the switch is the plugins' dependency in `Package.swift` only; keep it that way.
   - **The bundle always builds with the newest swift-syntax (decided 2026-11-06).** A binary carries its own parser and isn't part of the consumer's dependency graph, so it never constrains their swift-syntax pin, and the newest parser reads every older Swift version's syntax. This, not a lower floor, is the answer to macro packages that cap swift-syntax below 602: supporting 600/601 from source was prototyped and sized L (their parsers don't know `nonisolated` conformances or `nonisolated(nonsending)` in function types, so the formatted mocks don't compile, and every builder port would need raw-text fallbacks).
3. ☁️ **Plugins pass their file lists to the generator (#524).** The plugins already compute each target's source files, including Xcode 16 synchronised folders, but only hand them to the build system as `inputFiles`; the generator still reads the Cuckoofile's `sources` globs. Add a `--sources-list <file>` option (one path per line), have each plugin write the files it computed and pass it, and use that list instead of `sources` (with `exclude` and `regex` still applied). Plugin users then need no `sources` at all, and target membership is exact again. Snapshot-test the option; the SwiftPM runtime suite covers it through `CuckooPluginModular`.
   - ✅ https://github.com/nmcc24/Cuckoo/pull/38. Both plugins write the target's files to a list in their work directory (rewritten only when it changes) and pass `--sources-list`. A Cuckoofile module without `sources` mocks exactly those files, as paths rather than globs; a module with `sources` keeps its own, so entries that list files from several modules, or pick files out of a target, work as before. `exclude`, `regex` and the modular plugin's source module still apply. `SourcesListTests` pins the option, and the SwiftPM runtime suite's `CuckooPluginTestSources` target, whose Cuckoofile entry has no `sources`, runs it end to end.
   - **Done first (2026-10-25):** the `xcodeproj` option and the XcodeProj dependency (with AEXML and xcode-project-format) are removed. A leftover `xcodeproj` table fails with a message giving the `sources` line to write; the Cuckoofile article (`Source/Cuckoo.docc/Cuckoofile.md`) has a migration note. Until this item lands, that message doesn't mention the plugins, which still read `sources`.
4. ☁️ ✅ DocC documentation, a migration guide from 2.x, and a cookbook (MainActor view models, actors, Swift Testing). Four PRs (2026-11-05): the catalog with the API reference, getting-started and Cuckoofile articles (the README becomes an overview), the migration guide, then the cookbook. Publishing (GitHub Pages or Swift Package Index) is left for later; both serve the same catalog.
   - **PR 1, ✅ https://github.com/nmcc24/Cuckoo/pull/43:** `Source/Cuckoo.docc` with a curated landing page; doc comments on the runtime's public API (types 27% → 100%, members 38% → 95%; the rest are synthesized members such as `!=`); the 44 docc warnings in the collection matchers fixed; `scripts/build-docs.sh` and a `docs_linux` CI job that fail on any docc warning.
   - **PRs 2–4, combined in ✅ https://github.com/nmcc24/Cuckoo/pull/44 (one macOS CI run during GitHub's runner shortage):** articles `GettingStarted`, `Cuckoofile` (every key and option, and the `xcodeproj` migration note), `StubbingAndVerification` and `Matching`, under an Essentials topic. Their code examples were compiled and run against generated mocks once; their TOML examples are parsed by `CuckoofileTests.documentationExamples`, which used to read the README's. The README is an overview linking the articles, with the D2 platforms and the Swift 6.2 minimum.
   - **Migration guide:** `MigratingFromCuckoo2`: requirements and installation, Cuckoofile changes, isolation-following mocks, API changes (`MockManager.fail`, `Sendable` registry values, `mutating:`, `inout` closures, stub function generics, the OCMock bridge), behaviour changes (unstubbed calls, failure routing), the `MemberImportVisibility` Combine note, and what's new.
   - **Cookbook:** `Cookbook`: a MainActor view model, waiting for work started in a `Task` (with `eventually` until its removal; now by awaiting the `Task`), actor mocks, mocks in a Swift Testing suite, slow and hanging calls (the `then` recipes item 8 of §3.1 promised), a Swift protocol in front of an Objective-C type, and capturing a completion handler. Its examples were compiled and run against generated mocks once.
5. ☁️ ~~Optional `@Mockable` macro front-end that shares the model (§3.5).~~ **Dropped (decided 2026-11-08, nmcc24).** A working spike was built: the generator's model and builders split into a library shared by a peer macro behind a `Mockable` trait, mocks inside `#if DEBUG`, with 28 of the 30 Swift 6 fixtures compiling through it. It overlapped the build plugin, whose Cuckoo 2 limits are gone (prebuilt generator, `--sources-list`, sub-second generation); what it added was zero setup and mocks in the app's debug builds. Against that: with the trait on, users compile swift-syntax and are tied to its range, which the prebuilt generator exists to avoid; it can't mock protocols that inherit requirements, or classes, so users would still need the plugin; and it's a second way in to document and test.
6. ☁️ ~~Bring the OCMock bridge back as an opt-in SwiftPM product.~~ **Removed instead (decided 2026-11-05, D4 reversed).** `OCMock/`, `OCMockWrapper/` and `Tests/OCMock/` are gone. Upstream dropped the bridge from SwiftPM in 1.5, so it only ever shipped through CocoaPods, which D3 removes; no SwiftPM user had it. Bringing it back can't work as a plain dependency: OCMock 3.9.4 (May 2024, its latest) builds with `.unsafeFlags(["-fno-objc-arc"])`, which SwiftPM refuses in a version dependency, and a revision dependency stops anyone depending on Cuckoo by version (probed on 6.2 and 6.4). The only workable route was shipping a prebuilt OCMock binary, which wasn't worth it.
   - Migration guide (item 4, written): mock an Objective-C dependency through a small Swift protocol in front of it, or use OCMock directly in those tests (a root package may depend on it by revision).
7. ~~One source of truth for the generator's dependencies.~~ Moot: with Tuist gone (item 10), `Package.swift` and `Package.resolved` are the only manifest and lockfile.
8. ☁️ Rebuild the type-erased default implementation (`DefaultImplCaller`) for generic protocols on a `Sendable` box (M). ✅ https://github.com/nmcc24/Cuckoo/pull/41. Its closures read the default implementation from a shared `Cuckoo.DefaultImplementation` box instead of an `UnsafeMutablePointer`, so a nonisolated caller is checked `Sendable` and its closures are `@Sendable`. Capturing the generic types' metatypes in those closures needs `SendableMetatype` (Swift 6.2), on the default implementation's type and the mock's generic parameters, which rules out an isolated conformance there. `enableDefaultImplementation(mutating:)` is removed (decided 2026-11-03): it kept a pointer to the caller's variable after the call returned. A `struct` default implementation is now copied once and keeps the changes made through the mock; to share state, pass a class.
9. ☁️ Drop Rainbow (S). ✅ https://github.com/nmcc24/Cuckoo/pull/40. The generator used only its `.bold`, in the `--verbose` module summary and two error messages. Bold reached almost no one: the build plugins write to build logs, not a terminal. So the styling is gone with it, and the messages are plain text everywhere. With Stencil gone too (item 1), the generator will depend only on swift-syntax, swift-argument-parser and TOMLDecoder.
10. 🍎 Drop Tuist (decided 2026-11-02, M). ✅ https://github.com/nmcc24/Cuckoo/pull/39. Phase 2 item 0 kept it alongside SwiftPM until both agreed; they do (342/342). What only Tuist covers: the generator run over the whole Cuckoofile into one combined file (what `CuckooPluginSingleFile` and build-script users get, and the only place merged-import bugs like the SwiftUI `Namespace` clash show up), and an Xcode-project build with framework targets. If Tuist goes, replace the first with a SwiftPM test target using `CuckooPluginSingleFile`, or a matrix run into one file. Removing Tuist drops two macOS jobs per image, mise, the Makefile, `build_generator` and `Generator/Project.swift` with its separate lockfile, which makes item 7 moot. Size M.
   - Done: `Project.swift`, `Workspace.swift`, `Tuist/`, `Generator/Project.swift`, mise, the Makefile, `build_generator`, the `run` script, `.package.resolved` and Generator's lockfile are gone, and CI drops the Tuist macOS job and the Tuist iOS step.
   - The combined-file coverage moves to SwiftPM: `CuckooSingleFileMocks` gets every Cuckoofile module from `CuckooPluginSingleFile`, and `CuckooSingleFileTests` compiles and smoke-tests them (also in the `CuckooTests` scheme on the iOS simulator).
   - Found with it: the single-file plugin overrides every module's output with the same file, so with several modules only the last one written survived. Modules that share an output file are now joined into it, with the imports of all of them once at the top. The plugins' `--sources-list` lines now carry each file's Swift module, so a module without `sources` takes the files of the dependency with its name (or every file if none has it), with scoped imports.

11. 🍎 Xcode 27.2's linker warning on simulator builds ("address … points before section … target atom is ambiguous", S). ✅ Root-caused 2026-11-08: a bug in Apple's linker (ld 27106.1, Xcode 27.2), not in Cuckoo. It needs an x86_64 simulator object that declares an `@objc` protocol and a Swift protocol inheriting an Objective-C one, prelinked with `ld -r` (as Xcode prelinks each SwiftPM library target) and then linked. The fixtures' `ObjcProtocol` and the `NSObjectProtocol` protocols in `NSObjectProtocolInheritanceTesting.swift` do that, and the addresses point just before `CuckooTestSources.o`'s `__objc_protorefs`. A three-line file reproduces it without Cuckoo; arm64, a link without `ld -r`, or either declaration alone gives none. The earlier guess, the private fixture `ThisClassShouldNotBeMocked1`, was wrong: removing it changes nothing.
   - It showed for tvOS and watchOS because CI builds them for `generic/platform=… Simulator`, which builds both slices; iOS tests on one arm64 simulator. Xcode 26.6 and 27.1 don't warn.
   - CI now builds tvOS and watchOS with `ARCHS=arm64`: the runners are Apple Silicon, x86_64 adds no coverage for a plain-Swift runtime, and the two steps build one slice instead of two.
   - To report to Apple through Feedback Assistant (nmcc24 files it). Recheck on the next Xcode; the fixtures stay as they are, since they test what users write.
12. ☁️ Linux CI on Ubuntu 26.04 (S). ✅ https://github.com/nmcc24/Cuckoo/pull/59, after the draft https://github.com/nmcc24/Cuckoo/pull/56. The Linux jobs pinned `ubuntu-24.04` while GitHub moved `ubuntu-latest` to Ubuntu 26 (2026-10-19 to 2026-11-19, [actions/runner-images#14748](https://github.com/actions/runner-images/issues/14748)). They go back to `ubuntu-latest` (decided 2026-11-03, confirmed by nmcc24 2026-11-08). Until the move ends on 2026-11-19, that label can land on either image. The release's arm64 legs name `ubuntu-26.04-arm`, since arm64 has no `latest` label.
   - Verified by the PR's CI on an explicit `ubuntu-26.04` (kernel 7.0), since a local Docker can't reproduce the runner's host kernel. Every Linux job passed twice: Docker and `gh` are on the image, the container jobs' JavaScript actions run, and TSan starts and finds no races.
   - The `sysctl` is still needed: the kernel's default `vm.mmap_rnd_bits` on Ubuntu 26.04 is 32, above what TSan can map.
   - Job times match master's over two runs: the first run's slower TSan and bundle legs were back to 5m23s and 10m50s on the second.
13. ☁️ One build plugin, `CuckooPlugin` (decided 2026-11-08, M; raised by nmcc24 2026-11-05). ✅ https://github.com/nmcc24/Cuckoo/pull/60. `CuckooPluginModular` is renamed `CuckooPlugin`, and `CuckooPluginSingleFile` and the commented-out `CuckooPluginIndividualFiles` are removed. 3.0 is a major release, so there are no aliases (nmcc24): the migration guide says what SingleFile users change.
   - Measured on a bench package of 6 modules × 25 files (one protocol and one open class each), one test target per plugin, editing one file of one module. Linux, Swift 6.3, 4 cores: a body edit took 13–14 s with per-module files and 78–82 s with one file, an API edit 18–19 s and 112 s, regenerating every mock 47 s and 80 s. Mac (M1 Pro, Xcode 27.2, Swift 6.4.2, SwiftPM): 11.7 s and 41 s, 13 s and 53 s, 19 s and 37 s. The single file loses twice: every module regenerates, and its 119,000 lines compile as one job.
   - The generator built from source (debug) is about 10× slower than a release build on the same inputs: 44 s and 4.6 s for all six modules on Linux, 18.7 s and 2.0–2.5 s on the Mac. Release users get the prebuilt release generator.
   - SingleFile's one extra ability, an entry named after no dependency, is a hazard in a package with several test targets: every target would generate every other target's entries. The plugin keeps Modular's rule (each dependency's entry, plus the test target's own), and the docs say to name an entry that mixes modules after the test target.
   - The merged-import coverage stays: `CuckooSingleFileTests` gets its mocks from `CuckooSingleFileTestPlugin` (`Tests/SingleFile/Plugin`), a plugin target that isn't a product. CLI users whose modules share an `output` still get one joined file.
   - Not explained yet: inside the build, generation takes about twice as long as the generator run directly on the same inputs.
14. ☁️ Modern Swift APIs instead of Objective-C-era Foundation ones (S, decided 2026-11-07; before the first release that publishes the bundle). ✅ https://github.com/nmcc24/Cuckoo/pull/54 and https://github.com/nmcc24/Cuckoo/pull/55. The generator used `NSRegularExpression`, `.regularExpression` searches, `NSString` path methods and `CharacterSet` trimming, which on Linux link ICU's 44 MB data into the static binary; plain `import Foundation` costs nothing. Swift `Regex` (with `.wordBoundaryKind(.simple)` for ICU's `\b`), standard-library string operations and `Path`'s own path arithmetic replace them, with byte-identical mocks, and files that need Foundation import `FoundationEssentials` where it exists. The last pieces that needed swift-corelibs Foundation were `FileHandle.standardError`, `Error.localizedDescription` and Foundation's `String.compare`/`contains` overloads. `build-artifactbundle.sh` fails if ICU's data is in the binary. The Linux x86_64 binary went from 70 MB to 27 MB, arm64 to 26 MB, and the zipped Linux part from 25 MB to 8.3 MB. TOMLDecoder imports Foundation but doesn't pull it in. Two `NSRange` lengths that counted Characters instead of UTF-16 units went with them. The audit that came with it also:
   - moved the runtime's failure-message helpers to standard-library string operations;
   - replaced the generator's `nonisolated(unsafe)` logger with a task-local log level, and its `nonisolated(unsafe) static var configuration` with a `static let`;
   - fixed the plugins passing percent-encoded paths (`URL.path()`), which broke a project directory with a space in it;
   - dropped the `@available(iOS 16, macOS 13, …)` that mocks of primary-associated-type protocols carried, below Cuckoo's own platforms;
   - moved the tests to `URL(filePath:)`, `appending(path:)` and `Task.sleep(for:)`.
   Kept on purpose: `NSLock` in `Locked` (`Synchronization.Mutex` needs iOS 18 / macOS 15; revisit when D2 rises), `NSException` for Xcode's failing-call stop, and the generator's `glob(3)` wrapper.
15. ☁️ `Token: Sendable`, removing `FileRepresentation`'s `@unchecked Sendable` (S, sized M before looking). ✅ https://github.com/nmcc24/Cuckoo/pull/57. Files are generated concurrently, and their tokens cross tasks. The worry was `Reference`, the class a token's `parent` is held in, but nothing ever changed its value after the crawler created it: it holds the parent as declared, before its members are crawled. It's now immutable (`let value`, `Sendable`), `Token` refines `Sendable`, and `ComplexType`, its `Closure` and `Method.Signature` are marked `Sendable`. The output is unchanged.
16. ☁️ Optional: move the remaining XCTest suites to Swift Testing (L). ✅ https://github.com/nmcc24/Cuckoo/pull/58. 35 test files still subclass `XCTestCase`; 23 already use Swift Testing. Swift Testing runs its tests in parallel by default, which the runtime's task-local test state supports. It may also avoid the multi-core hang on arm64 Linux, which sits in swift-corelibs-xctest's run loop (unverified). Keep the XCTest failure route covered by at least one XCTest suite.
   - **Done:** every suite but two uses Swift Testing, and `swift test` runs 519 Swift Testing tests on Linux (generator and runtime). `IsolationXCTest` keeps the mocks covered from XCTest (3 tests), and `XCTestFailureTest` (Apple only, since swift-corelibs-xctest has no `XCTExpectFailure`) checks that a failure outside a Swift Testing test reaches XCTest through `XCTFail`. Two XCTest suites were exact or near duplicates of Swift Testing ones: `StubTest`'s copy was dropped, while `FailTest` keeps both halves because they cover different routes (the configuration's failure handler, and `Issue.record`). `DefaultValueRegistryTest` now registers defaults only for a private type and runs serialized, since the registry is global and the other tests now run in parallel with it. Test functions lose their `test` prefix, except where the new name would shadow a Cuckoo function the test calls (`any`, `verify`, `containsAnyOf` and so on).
17. ☁️ Plugin follow-ups from item 13 (S, approved by nmcc24 2026-11-08). ✅ https://github.com/nmcc24/Cuckoo/pull/61. Measured on item 13's bench (Mac M1 Pro, Xcode 27.2, Swift 6.4.2), both test targets on `CuckooPlugin`:
   - The generator writes a mocks file only when its contents change. Xcode recompiled every regenerated file: a body edit in one module now takes 13 s instead of 17 s, compiling only the edited file, and SwiftPM 6.5 s instead of 11 s. No-op builds stay no-ops. Touching the Cuckoofile in Xcode got slower, 52 s instead of 42 s, though nothing recompiles: Xcode then seems to run the generator commands about one module at a time. nmcc24 accepted that trade (rare case).
   - The plugins pass a target's files as `--source` arguments instead of a list file written when SwiftPM plans the build, so deleting `.build/plugins/outputs` no longer fails the next build with "missing inputs". A listing over 256 KiB (macOS limits a command line to 1 MiB) or an empty one still uses `--sources-list`. Xcode's Clean and a deleted plugin folder under DerivedData recovered already. The command's display name now names the target, since SwiftPM names a command by its display name and arguments, and two test targets depending on one module would otherwise share one command.
   - A generator built from source for a scheme that gathers coverage is instrumented, and printed "LLVM Profile Error: Failed to write file default.profraw" on every run, since the sandbox blocks the write. The plugins set `LLVM_PROFILE_FILE` into their work directory.
### Phase 6: Release and upstreaming (S) 🔄
- 3.0.0-beta tags on the fork. 3.0.0-beta.1 first: `version`, `Version.swift` and the changelog are bumped in a PR, then nmcc24 runs the `Release` workflow on master, first as a `dry_run` (the macOS universal build has never run in CI), then for real; it publishes a pre-release and smoke-tests the published tag on macOS and Linux. The audit before it (2026-11-08) found four release-workflow defects and four generator bugs, fixed first. 3.0.0-alpha.1 and 3.0.0-beta.1 were released and checked on 2026-11-12. The audit's other findings go into beta.2: runtime fixes, generator fixes, test and cleanup items, then the API changes, one PR each.
- 3.0.0-beta.3: matchers for `Sendable` mocks (decided 2026-11-13). `SendableMatcher` keeps a `@Sendable` closure; each matcher function returns one when its values are `Sendable` and a `ParameterMatcher` otherwise, and the stubbing proxies of `Sendable` and actor mocks take only the `Sendable` kind, wrapping each argument with a key path rather than a closure (no capture of a generic method's metatypes). Users' `Matchable` conformances are deprecated in favour of `equal(to:)`: the protocols are renamed `_Matchable`/`_OptionalMatchable`, with deprecated `Matchable`/`OptionalMatchable` aliases.
- Before 3.0.0 (decided 2026-11-14, after two independent reviews of beta.3 and beta.4): generator correctness, the plugin with Xcode projects, the runtime, release/CI, test hygiene and docs fixes, one PR each; real operator mocking and verification on isolated mocks, each after a design proposal (both done 2026-11-14: operators are named `operatorPlus`, `prefixOperatorMinus` and so on; a global-actor mock's verification proxy takes its actor, and `verifyNoMoreInteractions` checks it at run time). A third independent review of that bundle (2026-11-14) found three more items: an `ArgumentCaptor` read inside `inOrder` fills only when the block ends; the generator's `bindingSuperclasses` keys classes by simple name; and the release notes' link rewrite only handles plain relative links. A fourth review, of the fixes (2026-11-14), found more: `InOrder` is `Sendable` while its checks hold non-`Sendable` closures (no race found under TSan; S); no end-to-end test checks that each failure path passes the creating test (S); a protocol requirement taking a non-escaping closure written with `sending`, `borrowing` or `inout` gets a mock that doesn't compile, fixture 40 (class mocks leave such methods out; M); a qualified closure typealias, `Uploader.Completion`, is pasted without its scope (S); a typealias's target isn't resolved in the typealias's own scope (S); and members of a `private extension`, or a `fileprivate init`, aren't recognised as private in a class mock's default arguments (S). The generator's five (superclass keys, the closure specifiers, the qualified closure typealias, the typealias scope, private defaults) are fixed in the generator polish PR (2026-11-15): class and protocol mocks now record those closures, fixtures 40 and 41. Everything else left for later here is fixed before 3.0.0 too (decided 2026-11-15). Shortly before 3.0.0, the minimum Xcode becomes 27 on Apple platforms (S): CI drops the `macos-26` jobs and the release drops the generator's x86_64 macOS slice. It's always the last step before 3.0.0: any fix or work item that comes up goes ahead of it (decided 2026-11-15). The names a mock declares for Cuckoo carry its prefix (decided 2026-11-15, after an independent review of the plan): the runtime's associated types are `Cuckoo…` (`CuckooStubbing`), the mock's members `cuckoo…` in lowerCamelCase (`cuckooManager`), and generated types `__…` (`__DefaultImplCaller`, `__StubbingProxy_X`), so no user name is hidden in a mock and the generator no longer skips types for their names.
- Accepted risks (nmcc24, 2026-11-14), to revisit only if a user reports them:
  - The Linux prebuilt generator needs glibc 2.35 or newer (Ubuntu 22.04, Debian 12, RHEL 10 and later; not Amazon Linux 2023 or RHEL 9). Getting Started says so; a static musl build is the fix if needed.
  - The macOS generator's x86_64 slice is built but never run in CI: Intel Macs aren't supported. Master's runs build it with the universal bundle and smoke-test the bundle on arm64 (2026-11-17). It goes with the Xcode 27 minimum.
- Before 3.0.0, every finding of those reviews is fixed too (nmcc24, 2026-11-15), not left for later; only the accepted risks above stay. The runtime, test, docs and script findings are in one PR, and the generator and plugin ones (fixture 40, the typealias scopes, `bindingSuperclasses`, private-extension defaults and the rest) in another. The `ArgumentCaptor` read inside `inOrder` is documented in Stubbing and Verification (filling it inside the block would undo the block's checking order), the release notes' link rewrite handles titles, angle brackets and reference definitions, the public failure handler is removed (nmcc24, 2026-11-15: failures go to Swift Testing or XCTest, which each have a way to expect one), and `InOrder`'s `Sendable` is by design: like `MockManager`'s, its state holds recorded arguments, which are only reached through `Locked`, the runtime's `@unchecked Sendable` box for mutable state. The other two are immutable: `__SendingArgument`, which generated mocks use to pass on a `sending` value, and `Identity`, which only compares an object's identity.
- 3.0.0-beta.5 (released 2026-11-17): the second Fable review's fixes, the runtime ones in https://github.com/nmcc24/Cuckoo/pull/89 and the generator and plugin ones in https://github.com/nmcc24/Cuckoo/pull/91, which also removes the Cuckoofile options `glob` (sources are always globs) and `omitHeaders` (the file header is always written). `filenameFormat` and running the generator by hand stay for 3.x (nmcc24, 2026-11-16; see Cuckoo 4.0 below). A failure no Swift Testing test owns goes to `XCTFail` only, as in beta.4 (nmcc24, 2026-11-16): recording it as an issue too reported it twice under the Swift Testing/XCTest interop. The release was validated from a consumer package on macOS, the iOS simulator and Linux, with the prebuilt generator and no swift-syntax build.
- CI speed (2026-11-17). https://github.com/nmcc24/Cuckoo/pull/93 types the collection matcher tests' values once: three tests took about 20 s each to type-check, half a clean build. https://github.com/nmcc24/Cuckoo/pull/94 builds every `xcodebuild` step for arm64 only (the iOS step built the generator and swift-syntax for x86_64 too), builds and smoke-tests the universal macOS bundle on master's runs only, the one CI build of the Intel slice, and lets a pull request that touches only `CHANGELOG.md`, `README.md` or `docs/` skip the macOS and TSan jobs. Building tvOS and watchOS in one `xcodebuild` with two destinations crashes xcodebuild (exit 133, on Xcode 26.6 and 27.2), so they stay separate steps; two in parallel were slower.
- After beta.5 (2026-11-17): the open generator findings, fixed with a fixture each: a requirement naming `Self.Item`, a parent's associated type bound to a function type and used as a parameter, a member with an `isolated` parameter in a `@MainActor` protocol, and, found while fixing it, a matcher constraint that kept the `?` of an optional parameter with a specifier (`isolated (any Actor)?`, `sending T?`). The older tracker rows (an actor protocol with an associated type, a static `Void` requirement and a generic subscript in the type eraser, a module-qualified parent, names through two parents) compile since https://github.com/nmcc24/Cuckoo/pull/80, https://github.com/nmcc24/Cuckoo/pull/83 and https://github.com/nmcc24/Cuckoo/pull/85, now checked by fixture 69.
- The final review (2026-11-18): an independent review of the whole codebase at the 3.0.0 candidate found 62 findings (4 High), fixed before 3.0.0 in five PRs on master, each reviewed independently before it opened. They cover the crawler and inheritance (https://github.com/nmcc24/Cuckoo/pull/97), the runtime and docs (https://github.com/nmcc24/Cuckoo/pull/98), the builders (https://github.com/nmcc24/Cuckoo/pull/99), the plugin and Cuckoofile, and CI and release. The Xcode 27 minimum (https://github.com/nmcc24/Cuckoo/pull/96) goes on top of them, still last. The gaps the reviews found that master already had are fixed in one more PR.
- No exceptions (nmcc24, 2026-11-18). A failure the mock can't go on from, such as an unstubbed call whose return type has no default value, is reported to XCTest or Swift Testing, and then the process stops, on every platform. The Objective-C exception that let a synchronous XCTest test go on is removed: it unwinds through Swift frames without their cleanup, which Swift doesn't support, and left Cuckoo's task-local scopes open for the next tests. Xcode relaunches the test runner for the remaining tests; `swift test --parallel` isolates each XCTest test.
- Generated defaults (nmcc24, 2026-11-18), so that a missing stub fails its test without stopping the run. An unstubbed call returning a protocol mocked in the same Cuckoofile module returns a fresh `…Stub()`. One returning a struct from the sources with an unambiguous `init()` returns `Type()`, and an enum its first case without associated values. The failure is recorded first, so a default can't make a test pass. Classes and actors get none, since their initializers can have side effects. A registered default always wins.
- The known generator gaps (2026-11-18), fixed with a fixture each, 90 to 98, after https://github.com/nmcc24/Cuckoo/pull/97 and https://github.com/nmcc24/Cuckoo/pull/99: a typealias named through `Self`, next to a generic parameter of its name too; the type eraser's setters of a function typealias and of an implicitly unwrapped value; settable `@objc optional` properties and optional subscripts, whose setters Swift can't forward, so they record a failure (checked on Apple platforms only); with a default isolation, a `nonisolated` class's member takes the actor of the requirement it implements; and, found on the way, a requirement a class implements with a `static` or `final` member or in an extension. An independent review corrected https://github.com/nmcc24/Cuckoo/pull/97 on one point: a protocol refining a `nonisolated` one takes the default isolation, and only its inherited requirements are nonisolated (fixture 97). One wasn't a gap: Swift 6.2 to 6.4 give a type declared in an extension of a `nonisolated` type the default isolation, as the generator does (fixture 90). A sync and an async overload of one signature are stubbed and verified apart. Decided by nmcc24 (2026-11-18): the proxies get a generated `async` member holding the async overloads of such pairs, `stub.async.value()` and `verify(mock).async.value()`, which a synchronous block can use, `inOrder`'s included; `stub.value()` and `verify(mock).value()` are always the sync one. It replaces the `async` verification member of https://github.com/nmcc24/Cuckoo/pull/99, which remains, with an `async` stubbing member, only for a type with a member named `async`. A second review (2026-11-18) added: both proxies pair the overloads by one key, whatever they return; a superclass's `static`, `final` and extension members hide the requirements a subclass's protocol states; a shadowed typealias is named through a `__CuckooSelf_` typealias the mock declares, generic ones included; an `override` in an extension stays mocked; and, found on the way, a typealias of an associated type in a generic member is cast for the opened existential (fixture 98). A member's generic parameter named like the protocol's associated type stays unmockable, as Swift rejects it in the generic mock; Stubbing and Verification documents it with the workaround, renaming the parameter. Found after the reviews (2026-11-19), with fixture 96 and runtime tests: an `@objc` member an extension declares, every member of an `@objc extension` included unless it's `@nonobjc`, is overridden where it implements a requirement, also of a protocol the extension states, as `@objc extension Base: Chiming`; and a class member with fewer effects implements its requirement, a `throws(E)` one an untyped `throws` included, as does one writing `Self` or an associated type as a concrete type, `func make() -> Int` for `func make() -> Output`, in a `where` clause too, and a protocol's typealias as what it stands for; each placeholder stands for one whole type, the same one throughout, narrowed by the class's typealiases. A `throws` or `throws(E)` member can't implement a `rethrows` requirement, which Swift rejects. A requirement naming `Self` that the class leaves to a default implementation is left out of the class's mock. A requirement that a superclass outside the sources implements, as `NSObject`'s `description`, stays a documented limitation, since the generator doesn't read other modules. An `@objcMembers` class's extension members stay the class's unless they say `@objc`, since only the compiler knows which of them Objective-C represents.
- Three Fable reviews (2026-11-19): three independent reviews of the whole codebase, overlapping so that each part was read three times, found 44 items. Each was agreed one by one (fix, warn, document or decline) and fixed in https://github.com/nmcc24/Cuckoo/pull/107 (generator), https://github.com/nmcc24/Cuckoo/pull/108 (runtime and public API) and https://github.com/nmcc24/Cuckoo/pull/109 (plugin, CI, release and docs), each reviewed independently before it opened. Decided along the way (nmcc24, 2026-11-19 and 20):
  - A property's type is guessed only from a literal, a cast or a standard-library call; any other initializer call needs an annotation, with a warning (no lookup of failable initializers).
  - The superclass spy and the default implementation are enabled only before a mock's first stub or call, through a one-way flag; `reset` clears invocations and stubs and never reopens it.
  - `eventually` is removed: fire-and-forget work is made awaitable instead, the Swift 6 way, and an XCTest test can fulfil an expectation from a `then` closure. Polling kept producing bugs and complexity.
  - `thenReturn(contentsOf:)` replaces `thenReturn(inOrder:)`, which is deprecated and goes in 4.0.
  - `createMock` takes class mocks only (https://github.com/nmcc24/Cuckoo/pull/111), after an independent review of the plan: a protocol mock's initializer calls none of its members.
  - Declined: `sending` matchers on isolated mocks (they rejected safe `@MainActor` tests that keep a captor; documented instead: test a `@MainActor` mock from a `@MainActor` test), a single tuple parameter printed as two arguments, a toolchain with neither test framework, repeated plugin warnings, release images pinned by digest (Dependabot doesn't update `container:` images; the build-provenance attestation covers provenance) and a lower swift-argument-parser floor (releases declare no generator dependencies, and CI tests only the pinned version).
  - Kept, after asking whether each is needed: the `.cuckoo()` trait and static mocking, `inOrder` with `strict: false` by default, the `Sendable` `ArgumentCaptor`, `verifyNoMoreInteractions`, and the generated struct and enum defaults (a crash can't be caught in-process, and a forgotten stub mustn't stop the run).
  - 3.0.0-beta.6 is cut before the Xcode 27 minimum, https://github.com/nmcc24/Cuckoo/pull/96, so the release workflow's new steps (the draft before the tag, the attestation, the Xcode project with the prebuilt bundle) run once before 3.0.0.
- Generator fixes from the same integration (2026-12-14, for the next beta): a `Sendable` mock's lone parameter of type `AnyObject` got the key path `\.self`, which can't be rooted at `AnyObject`; a lone parameter now takes the matcher's own `Sendable` matcher (fixture 100). A parameter beside others keeps its `\.N` key path, which is `Sendable` in the Swift 6 mode and, in the Swift 5 mode, only with `InferSendableFromCaptures` (documented in the requirements; a mock can't name a `Sendable` key path without that inference, and a `@Sendable` closure would capture a generic member's metatypes). A joined file makes a source's `public import` public only when that source declares a public mocked type or a public top-level typealias (which a public mock may name or expand, so its module must stay public; the independent review found that case): under `InternalImportsByDefault`, other sources' public imports warned as unused. A source that declares a public mock and a public import only its other declarations use still warns; the generator can't tell which module a type comes from.
- Same-name types across modules (found integrating beta.6 into an app, 2026-12-14; for the next beta, nmcc24). A test target's entry mocking two modules that both declare a name, `SavingsAccountEntity`, generated one file importing both, so the name was ambiguous wherever a mock used it; the scoped imports only cover types declared in listed files. Chosen (nmcc24, over qualifying names as `Module.Type`, which only works for listed types, and a documented workaround): the plugin writes each Swift module's mocks to a file of their own, `GeneratedMocks_<Entry>+<Module>.swift`, for the modules a `sources` table names or the plugin passes, and a file of one module's sources leaves out the entry's other modules unless its sources, or the files of the parents its types inherit from, import them (the second review: narrowing the other testable imports dropped a module or its `public` for single-module entries). A directory `output` gets the same per file; a single output file still imports every module. Where a module's files import another module declaring the same name (`DependencyResolver` in many modules), the module's own type is imported by name: the plugin passes every file of the modules it can see with `--declarations-list` (the test target's recursive dependencies; an Xcode project's targets by display name and its packages' targets), read only for top-level type names, and only for the entry's modules and what they import. The list is a command input; the files in it aren't, so an edit alone doesn't rerun every generator (chosen to keep monorepo builds fast). Module selectors (`App::Namespace`, SE-0491) would qualify names inline once Swift 6.4 is the minimum.
- No 2.x pull requests to Brightify (nmcc24, 2026-11-15): fixes there would make the fork answer for 2.x not breaking. The 3.0 offer was posted as Brightify/Cuckoo#605 (2026-11-15): a `3.0` branch upstream, or the fork linked from upstream's README.

### Later: Cuckoo 4.0
- Hide `Matchable` from users (decided 2026-11-13). Rename `_Matchable`, `_OptionalMatchable` and their `Sendable` refinements back to `Matchable` and so on under `@_spi(CuckooGenerated)`, have the mocks `@_spi(CuckooGenerated) import Cuckoo`, and remove the deprecated aliases. The public API that takes the protocols today (property `set`, `or`/`and` on values) needs concrete overloads first, since public API can't mention an SPI type. A hard break, so only in a major release (M).
- Remove `thenReturn(inOrder:)`, deprecated in 3.0 for `thenReturn(contentsOf:)` (decided by nmcc24, 2026-11-20) (S).
- Reconsider running the generator by hand (raised 2026-11-16). The build plugin is the supported route; the command-line generator, with the Cuckoofile's `output` and `filenameFormat`, serves projects that check their mocks in or generate them from a script. nmcc24 leans towards dropping it: mocks generated outside the build go stale and race Xcode's own builds. 3.0 keeps it (S).

---

## 5. Decisions
- **D1 (decided 2026-10-22):** keep the name **Cuckoo**. 3.0 is a major version of the same package, developed in the fork and offered upstream.
- **D2 (decided 2026-10-22):** baseline **iOS 17 / macOS 14 / tvOS 17 / watchOS 10**, with newer compiler and OS versions unlocking extra features (§3.4). A higher floor isn't needed for fixture 17: projects annotate APIs like `any AsyncSequence<_, Never>` with `@available`, and Cuckoo propagates that.
- **D3 (decided 2026-10-22):** drop CocoaPods, the podspec and the `run` script. SwiftPM build-tool plugins plus a prebuilt generator binary are the only distribution.
- **D4 (decided 2026-10-22, reversed 2026-11-05):** ~~keep the OCMock bridge as an opt-in SwiftPM product.~~ **Remove it.** SwiftPM users never had it (upstream dropped it from SwiftPM in 1.5), CocoaPods is gone (D3), and OCMock's unsafe build flag rules out a version dependency (Phase 5, item 6).

## 6. Working remotely
- Cloud sessions run on Linux: no Xcode, no Apple simulators. Linux checks run in the `swift:6.x` Docker images.
- Phase 0 exists so most work (generator, runtime, snapshots, matrix) is ☁️ and verifiable on Linux.
- Apple-only verification (macOS `swift test`, the `CuckooTests` scheme on the iOS simulator, tvOS and watchOS build-for-testing) runs on the maintainer's Mac before a push, and in GitHub Actions on `nmcc24/Cuckoo` as the final gate.

## Sources
- Swift 6.4 overview: https://www.avanderlee.com/concurrency/swift-6-4-whats-new-in-concurrency/ and https://www.infoq.com/news/2026/09/swift-6-4-released/
- Swift 6.3 release: https://swift.org/blog/swift-6.3-released/
- swift-mocking announcement: https://forums.swift.org/t/introducing-swift-mocking-a-testing-framework-based-on-parameter-packs/83463
- Upstream issues: https://github.com/Brightify/Cuckoo/issues
