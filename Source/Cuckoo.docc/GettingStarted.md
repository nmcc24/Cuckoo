# Getting started

Add Cuckoo to a test target, generate mocks with a build plugin, and write a first test.

## Overview

Cuckoo has two parts: the `Cuckoo` library that tests link against, and a generator that reads your sources and
writes a mock for each protocol and class. A SwiftPM or Xcode build plugin runs the generator on every build, so
the mocks always match the code.

### Requirements

- Xcode 27 or later on an Apple silicon Mac, or Swift 6.3 or later on Linux. The Swift 6 language mode is
  recommended; the mocks also compile in the Swift 5 mode, which CI tests only for a few plain mocks, with the
  `InferSendableFromCaptures` upcoming feature (which Xcode's Approachable Concurrency setting turns on) when
  concurrency checking is complete.
- iOS 17, macOS 14, tvOS 17 or watchOS 10, or Linux. CI runs the tests on the macOS and iOS simulator of its
  Xcode images, the current releases, and builds for tvOS and watchOS; it doesn't run the oldest versions.
  The maintainer runs the tests on the iOS 17.5 simulator too.

### Add the package

Add Cuckoo to the test targets only; the mocks and the library don't belong in an app.

In `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/nmcc24/Cuckoo.git", exact: "3.0.0-beta.11"),
],
targets: [
    .testTarget(
        name: "AppTests",
        dependencies: ["App", .product(name: "Cuckoo", package: "Cuckoo")],
        plugins: [.plugin(name: "CuckooPlugin", package: "Cuckoo")]
    ),
]
```

> Note: The 3.0 betas are published on the fork, `https://github.com/nmcc24/Cuckoo.git`. A version requirement
> such as `from: "3.0.0"` never picks a pre-release, so name the beta exactly. Once 3.0.0 is out, depend on it
> with `from: "3.0.0"`.

In an Xcode project, add the package with File > Add Package Dependencies, link the `Cuckoo` library to the test
target, and add the plugin under the test target's Build Phases > Run Build Tool Plug-ins. Xcode asks you to trust
the plugin the first time it runs; on CI, pass `-skipPackagePluginValidation` to `xcodebuild`.

### How the plugin generates

`CuckooPlugin` generates one file of mocks per target the test target depends on, from the Cuckoofile entry with
that target's name, plus one from the entry named after the test target itself. Each file is its own build step, so
a change in one module regenerates and recompiles only that module's mocks, and the steps run in parallel. An entry
that lists its own `sources` is the exception: it may read any file its mocks can use, so a change to any of them
regenerates it. In a package, leave `sources` out of an entry named after one of the test target's dependencies: the
plugin passes that module's files itself, and the entry then depends on those alone.
An entry whose files belong to several modules, the test target's own or one with a table of `sources`, gets one
file per module, which imports only that module and what its files import. The plugin also passes the files of the
modules it can see, which the generator reads only for the names of their types.

Xcode prints each package target's plugin commands, with every file they read, on one line of the build log, which
can run to hundreds of kilobytes. Some log formatters take minutes on such a line: xcbeautify's time on it grows with
the square of its length. If one stalls after "Process build tool plug-in results" while `xcodebuild` is idle,
shorten long lines before it, and keep the full log apart, where a long test failure or diagnostic it cuts stays
whole:

```sh
set -o pipefail && xcodebuild test … | tee xcodebuild.log | awk '{ print substr($0, 1, 4000); fflush() }' | xcbeautify
```

A release's plugin runs a prebuilt generator, on macOS (arm64) and on Linux (x86_64 and arm64), so your build
doesn't compile swift-syntax: a release doesn't even declare the generator's dependencies, so its swift-syntax
doesn't constrain the version your other packages, such as macro packages, resolve. A dependency on a branch, or on
a commit other than a release tag's, instead builds the generator from source with the plugin, with swift-syntax
`603.0.0..<605.0.0`.

Each release's zip carries a build-provenance attestation, so
`gh attestation verify CuckooGenerator.artifactbundle.zip --repo nmcc24/Cuckoo` checks that the release workflow built
it.

On Linux the prebuilt generator needs glibc 2.35 or newer: Ubuntu 22.04, Debian 12, RHEL 10 or later. On an older
distribution, such as Amazon Linux 2023, it fails to start with "version `GLIBC_2.35' not found"; depend on a
commit instead, which builds the generator from source.

### Write a Cuckoofile

The plugin reads `Cuckoofile.toml` at the root of the package or project. The smallest one names the module whose
types you want mocked:

```toml
[modules.App]
testableImports = ["App"]
```

With no `sources`, the entry mocks every file of the test target's dependency named `App`. See <doc:Cuckoofile>
for every key.

In an Xcode project, Xcode doesn't tell the plugin what a test target depends on, so name the entry after the test
target and list the files to mock, those of a package's product too:

```toml
[modules.AppTests]
testableImports = ["App"]
sources = ["App/**/*.swift"]
```

### Write a test

Each mocked type `Greeter` gets a mock `MockGreeter`, with the same initializers. Mocks are internal, like the
test's own code, and the test imports the mocked module with `@testable`:

```swift
import Cuckoo
import Testing
@testable import App

@Test(.cuckoo())
func welcomesTheUser() {
    let greeter = MockGreeter()
    stub(greeter) { stub in
        when(stub.greet(name: any())).thenReturn("Hello")
    }

    let screen = WelcomeScreen(greeter: greeter)

    #expect(screen.title == "Hello")
    verify(greeter).greet(name: "Ann")
}
```

A test that only needs a mock to pass along, with no stubs, creates it with
`MockGreeter().withEnabledDefaultValues()`: its unstubbed calls return the default values the test injects with the
`.cuckoo(defaultValues:)` trait instead of failing.

A mock declares names of its own for Cuckoo, which all start with `Cuckoo`, `cuckoo` or `__`, such as
`CuckooStubbing` and `cuckooManager`. Don't give your own declarations such names: they would clash in the mock.

The `.cuckoo()` trait is optional for instance members: it gives the test its own configuration and its own
registry for static members' stubs. In XCTest, wrap code that uses static members in `withStaticStubs { }`.

A call that no stub matches fails the test, then returns a default value so the test can go on. See
<doc:StubbingAndVerification> for stubbing, spies, default implementations and verification, and <doc:Matching>
for matching arguments.
