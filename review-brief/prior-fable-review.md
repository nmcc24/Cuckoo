# Fable review of Cuckoo 3's final state

Reviewed: `xcode27-minimum` at f3752626, the head of draft PR https://github.com/nmcc24/Cuckoo/pull/96 (2026-11-18).
Six Fable reviewers, one area each: CI and release, plugins and Cuckoofile, builders, crawler and tokens, runtime, tests and docs. Each finding was reproduced in a scratch copy, and the High ones were re-checked on the Mac. Sizes: S / M / L.

## High
1. **#96 regression: actor protocol with a `sending` parameter.** `Generator/Sources/Internal/Tokens/Method.swift:355` (`implementationArguments` emits `recordedValue`), used at `Builders/MockMembersBuilder.swift:243`. `protocol P: Actor { func j(s: sending NS) async -> Int }`, also in sync, `inout`, optional, array, `consuming` and escaping-closure forms: "sending 'p0' risks causing data races". Fix: in actor mocks, `implementation(self, __p0.value)` (checked by hand; also fixes 26 for actors). Add the shape to fixture 07/61. S.
2. **#96 regression: actor protocol pack method returning the pack.** `func combine<each T>(_ v: repeat each T) -> (repeat each T)` on an Actor: "sending value of non-Sendable type '(repeat each T)'". No verified fix (hoisting the pack into a `let` still fails). Safe option: keep handing `invoke` the recorded arguments for actor mocks' pack members. Add to fixture 14. S–M.
3. **Generator stack overflow.** `Tokens/FileRepresentation.swift:59-66` (`TypeNames.canonical`), via `resolve` :84 and `mergingInheritance` :119-127. `protocol Error: Swift.Error {}` or `class Thread: Foundation.Thread {}` crashes the generator (exit 138), so the whole module gets no mocks. Fix: never resolve to the declaration itself; add a visited set; strip only the module's own name. The same guard fixes cyclic inheritance (48). S.
4. **(Medium–High) Release-build deadlock.** `Source/MockManager.swift:401-427` (reset / clearStubs / clearInvocations) and `DefaultValueRegistry.swift:53-59`: with `_ = withLock { … }`, -O releases the removed values inside the lock, and a deinit that reads the mock re-locks. `swift test -c release` hangs in the repo's own `clearingReleasesValuesOutsideTheLock` and `replacedAndResetValuesAreReleasedOutsideTheLock`. Fix: `let removed = …; withExtendedLifetime(removed) {}` at all six `_ = withLock` sites (also `DefaultValueRegistry.swift:49`, `Mock/DefaultImplementation.swift:26`). Consider a release-mode `swift test` CI leg. S.

## Medium
5. Plugin `CuckooPlugin.swift:143-160`, `CuckoofileScan.swift:17-19`: every Xcode project with several test targets gets a false "entry names no target" warning, our `Fixtures/XcodeProject` included. Fix: accept every project target's name. S.
6. Plugin `CuckooPlugin.swift:18-25, :35-39, :132`: C, C++ and Objective-C targets' files reach the generator (a mock of a C++ class breaks the build). Fix: `SwiftSourceModuleTarget` only, or filter to `.swift`. S.
7. `Glob.swift:90-126`, `Generator.swift:75`: glob metacharacters in real directory names (`[v2]`, `Feat{A}`) make sources vanish without a warning. Fix: escape the prefix and the directories the `**` walk appends. S–M.
8. Plugin `CuckooPlugin.swift:34, 44-51`: the self-entry warning fires for every third-party test dependency. Fix: drop it, or warn only when imports name the module. S.
9. `GeneratorHelper.swift:230`: an `isolated` parameter plus a non-escaping closure parameter doesn't compile. `run<T>(isolation: isolated (any Actor)?, _ body: () async throws -> T)` fails on 6.3 and 6.4; the non-generic form fails on 6.4 only. Fix: the local function takes the isolated parameter, or crash-forward. M.
10. `TypeErasureBuilder.swift:194, :273`: a settable closure-typed property or subscript in the type eraser: "assigning non-escaping parameter". Fix: `@escaping` in the setter's storage type. S.
11. `MockBuilder.swift:25`: types nested two levels deep can't name the outer scopes' types. Fix: qualify them. M.
12. `FileRepresentation.swift:157-164`, `ProtocolDeclaration.swift:284`: members merged from a non-isolated parent become `@MainActor`, and the conformance crosses isolation. Fix: mark them `nonisolated`. M.
13. `Crawler.swift:201, :254-257, :487-497`; `ProtocolDeclaration.swift:284-298`: `defaultIsolation = "MainActor"` ignores `nonisolated` from a superclass, a parent protocol or an enclosing type. M.
14. `Crawler.swift:1343-1348, :837, :1069`: a subclass's `final override` or unavailable override is dropped, so the base member comes back and fails to compile. S.
15. `Crawler.swift:189`: everything nested in a `final class` is silently dropped. Fix: crawl it as a namespace. S.
16. `Crawler.swift:361-421`: local types in `#Preview` closures and `deinit` bodies get mocked and fail to compile. Fix: skip the children of code blocks, closures and `deinit`. S.
17. `ProtocolDeclaration.swift:126-135`: a fixed parent associated type stays named in other associated types' constraints and where clauses ("cannot find type 'Item'"). M.
18. (Medium–Low) `FileRepresentation.swift:125`: a subclass of a generic superclass (`Child: Base<Int>`) silently gets none of the superclass's members mocked. M (S to list them as unmocked members).
19. `MockManager.swift:273-283`, `VerifiedCall.swift:15`: `with(returnType:)` doesn't check the return type: verify passes for the wrong type, and `never()` fails. S (document) or M (filter).
20. Docs `Matching.md:19-20` say optional collections match a plain collection value; `[1]` against `[Int]?` doesn't compile (no `_SendableOptionalMatchable` for Array/Set/Dictionary). S (docs) or M (conformances).
21. (Medium–Low) `release.yml:169`: no every-leg check, and `build-artifactbundle.sh`'s merge accepts missing triples. Fix: a `ci_passed`-style check, and require all three triples. S.
22. (Medium–Low) `release.yml:193`: no `pipefail`, so an empty checksum passes. Fix: `defaults: run: shell: bash` plus a 64-hex check. S.
23. (Low–Medium) An `ArgumentCaptor` on a non-escaping closure parameter crashes (SIGTRAP), in stub and verify; undocumented. S–M.
24. (Low–Medium) `Crawler.swift:761-771, :1830-1832`: a typealias of a closure typealias, and a generic alias nested in itself, aren't treated as closures. S.
25. (Low–Medium) CHANGELOG Unreleased has no breaking-changes line for the invoke change (875977a6): mocks checked in from beta.5 must be regenerated. S. (Moot if the change is reverted.)
26. (Low–Medium) `MockMembersBuilder.swift:232`: unused `__pN` warning when a `sending` parameter's forward is a crash helper (actor, static, `~Copyable`, variadic, `Self` members). S.

## Low (all S unless noted)
27. Plugin: an entry named after a target whose module name differs (`My-Core` vs `My_Core`) gets "names no target"; name the module in the message and docs.
28. Cuckoofile: a wrong value type (`sources = "x"`) gives a misleading "Define modules as tables" hint.
29. CLI by hand: an entry without `sources`, or with an empty array, silently writes an empty file.
30. Glob: `**` not followed by `/` matches nothing.
31. `CuckoofileScan.swift:50-68`: a one-line inline `modules = {…}` is missed; escaped quoted keys and `'"""'` literals are misread.
32. `inout sending` doesn't compile (`MethodParameter.swift:81`).
33. `inout some P` doesn't compile; skip it with a warning.
34. A non-escaping closure taking a pack expansion doesn't compile (`Method.swift:390`).
35. A subscript labelled `p0` loses its label (`MethodParameter.swift:28`).
36. `Self.Type` / `Self.Protocol` aren't rewritten (`SelfResolution.swift:30`).
37. TypeGuesser takes `Kind.Make()` / `Factory()` function calls for initializers (`TypeGuesser.swift:129-149`).
38. A subscript with `_modify` is read as read-only (`Crawler.swift:1001`).
39. `@objc optional var` isn't marked optional (`Crawler.swift:1105`).
40. An extension's `@available` and where clause are lost for nested types (`Crawler.swift:296-315`).
41. `unmockedProtocols` is keyed by simple name: `A.Bad` also removes `B.Bad` (`Crawler.swift:266`, `CLI/Generator.swift:219-225`).
42. A backticked type name makes the output unparseable.
43. `@available` arguments are split on every comma: a message containing commas reads as "unavailable" (`Crawler.swift:1454-1458`, `Attribute.swift:21-24`).
44. A parent requirement restated with a different spelling isn't deduplicated: redeclaration.
45. A non-escaping closure over an associated type in a generic method gives a cast warning in the type eraser.
46. A class with sync and async `f()` gives a redeclaration in the verification proxy.
47. A protocol subscript with a closure parameter gives a Sendable error.
48. Invalid source traps: `protocol : P` crashes at `FileRepresentation.swift:87`, and cyclic inheritance overflows the stack (fixed by 3's guard).
49. `reset`, `clearInvocations` and `clearStubs` on a global-actor mock don't check the actor (`CuckooFunctions.swift:26-44`).
50. XCTest: a crash failure is reported twice, and the task-local configuration leaks into the next test (`MockManager.swift:478-486`).
51. The XStub default implementation ignores the creating scope's defaults (`MockManager.swift:204-205`).
52. `HasGlobalActor.cuckooGlobalActor` (`Mock/Mock.swift:42`) has no doc comment.
53. Docs: a bare literal matches only its default type (`1.5` vs `Float`); add a sentence to Matching.md.
54. Docs `StubbingAndVerification.md:108-109`: a nested tuple has no default and crashes; say "flat".
55. Fixture 68: add an Actor protocol with an isolated parameter returning a non-Sendable value.
56. CI: the master concurrency group can cancel a pending run when merges land close together.
57. CI: the must-fail fixtures 32 and 51 can hide region-isolation regressions. S–M.
58. Release: the `.remote` manifest is never tested before publishing.
59. `check-version.sh` doesn't check the final release's Getting Started pin.
60. Actions are pinned by mutable tags.
61. The roadmap still says "macOS universal" at lines 451, 454 and 506.
62. Cosmetic: in `CLI/Generator.swift`, the duplicate-declarations doc comment sits above `withoutDescendants`.

## Held up
Doc examples compile and pass; 20 runtime mutations were each caught by a named test; the matrix gives 62 ok and 2 expected failures; macOS TSan reports no races; no Objective-C-era APIs in the generator; generation time scales linearly; the runtime side of the invoke change is clean.
