# The Cuckoofile

Tell the generator which files to read, which types to mock and what to import, in `Cuckoofile.toml`.

## Overview

`Cuckoofile.toml` sits at the root of the package or Xcode project, where the build plugin looks for it. It holds
one table per module of mocks, `[modules.<Name>]`, and an optional top-level `output`:

```toml
# The file a module without its own `output` writes to. The build plugin picks the output itself.
output = "Tests/Generated/GeneratedMocks.swift"

[modules.App]
imports = ["Foundation"]
testableImports = ["App"]
sources = ["Sources/App/**/*.swift"]
exclude = ["AppDelegate"]

[modules.App.options]
keepDocumentation = false
defaultIsolation = "MainActor"
```

A key Cuckoo doesn't read, such as a misspelled `testableImport` or an option outside the `options` table, is a
build warning that names the keys Cuckoo knows there.

An entry's name matters with the build plugin. `CuckooPlugin` generates one file per dependency of the test
target, from the entry named after that dependency's target, plus one from the entry named after the test target.
A target `Pay-Kit` has the entry `[modules.Pay-Kit]`, though its module is `Pay_Kit`, and a target whose name has a
space has a quoted key, `[modules."Pay Kit"]`; an entry named after the module is a warning that gives the target's
name. A `sources` table's keys stay module names. A
dependency without an entry gets an empty file, and an entry named after neither isn't generated for that target. A
target that gets no entry at all is a build warning. To mock files from several modules in one entry, name it after
the test target and list its `sources`. (The plugin works the same on a regular target, such as a module of mocks
that several test targets share.)

A dependency is a library or executable target the test target depends on directly, or a target of a package product
it depends on: the dependencies of those dependencies aren't mocked unless an entry lists their `sources`. Xcode
tells the plugin nothing about a test target's dependencies, neither the targets of its own project nor packages'
products. So in an Xcode project, a test target has one entry, named after it, which lists its `sources`, as in
Cuckoo 2, with a `sources` table to name a package product's module; a test target that uses the plugin without
such an entry fails with a message saying so, and so does one whose entry lists no `sources`.

### Sources

- term `sources`: The files to read, relative to the Cuckoofile, as globs. `*` matches within a folder, `**`
  matches any number of folders except hidden ones such as `.build`, `{A,B}` matches either name, and `?` one
  character. A folder whose name has one of these characters, such as the Cuckoofile's own folder or one a `**`
  walks into, is matched as it is; in a pattern, write the character with a backslash before it, `\\[Legacy\\]` in
  TOML's basic string, or `?` in its place. A `**` that isn't a whole folder name, as in `Sources/**.swift`, is a
  `*`. A pattern that matches no file is a warning:

  ```toml
  [modules.App]
  sources = ["Sources/App/**/*.swift", "Sources/Shared/{Clock,Store}.swift"]
  ```

  Or a table of them by the Swift module the files belong to. The mocks then refer to each type by its module,
  so a type that another import also declares, such as SwiftUI's `Namespace`, isn't ambiguous in them:

  ```toml
  [modules.AppAndCore]
  sources = { App = ["Sources/App/**/*.swift"], Core = ["Sources/Core/**/*.swift"] }
  ```

  With the build plugin, and with a directory `output`, each module's mocks also go in a file of their own, which
  imports that module, what its files import and what the files of the parents its types inherit from import, but
  not the entry's other modules. So a type that two of the modules declare, even in a file the entry doesn't list,
  means in each module's mocks what it means in that module's code. Where a module's files import another module
  that declares the same name, the module's own type is imported by name: the build plugin passes the files of
  every module it can see (in a package, the targets the test target depends on; in an Xcode project, the project's
  targets, by the module name Xcode gives the target's product name), which the generator reads only for the names they declare. A target whose
  `PRODUCT_NAME` is `Payments`, which `PRODUCT_MODULE_NAME` follows by default, is `Payments`, whatever the target is
  called. Separate targets that share a `PRODUCT_NAME`, such as one per platform, are read as one module, so a type that
  only one of them declares can be imported by name where the other is built: declare it in a file both build, or give
  the targets their own `PRODUCT_NAME`. The plugin can't read the other build settings, so a target renamed with
  `PRODUCT_MODULE_NAME` alone gets its module from the `sources` table: a target holding a file the table lists under
  `Payments` is `Payments`. One the entry only imports isn't matched, so its same-named type can stay ambiguous: set its
  `PRODUCT_NAME` to the module's name, or list the file declaring that type in the table under its module. Those files
  aren't inputs of the build step, so a same-named type added to another module shows in the mocks when the
  entry's own files or the list of files change. Run by hand, list the file declaring the module's own type. A
  member a mock inherits from another module's protocol or class names that module's types: where the mock's module
  declares the same name, or imports another module that does, the generator writes it with a module selector,
  `Core::Receipt`. A name the parent's module takes from an import the generator doesn't read, such as
  Foundation's, is written as the member writes it: write it qualified there. A single output file imports every
  module, so a name two of them declare stays ambiguous in the other mocks: there, give such modules an entry each.

  In a package, the build plugin lets you leave `sources` out to mock the files of the test target's dependency
  that has the entry's name. The entry named after the test target mocks its dependencies among the package's own
  targets; another package's modules get an entry of their own, or are listed in `sources`. The plugin lists the target's own files, so this follows the target's membership, and
  tells the generator which module the files belong to, as the table form does. An Xcode project's entries list
  their `sources`. An entry that sets `sources` is regenerated when a file its mocks can use changes, since its
  patterns may match any of them: in a package, a file of the test target or of the package's targets it depends on,
  directly or not, and of the entry's own module, which for the entry named after the test target is every direct
  dependency; in an Xcode project, which doesn't say which targets a test target depends on, a file of any of the
  project's targets, not a package's, which Xcode doesn't tell the plugin about either. A file they don't include, such as one in a
  folder or package outside them that a pattern reaches, isn't an input of the build: editing it leaves the mocks
  stale until another change regenerates them. So in a package, leave `sources`
  out of an entry named after a dependency unless it picks some of the module's files: the entry then depends on
  that module's files alone.
- term `exclude`: Protocols and classes not to mock, such as `["AppDelegate", "LegacyService"]`, each named as its
  module qualifies it: `Store` is a top-level type, and `Settings.Store` the one nested in `Settings`. In an entry
  whose `sources` table spans several modules, a name may also start with its module, as `Core.Store`. A name that
  matches no type of the sources is a warning.
- term `regex`: Mock only the protocols and classes whose name, qualified as `exclude` reads it, matches one of
  these regular expressions: `regex = ["Service$", "^Repository"]`. A single pattern needs no array:
  `regex = "Service$"`. A pattern that matches no type of the sources is a warning.
- term `globalActors`: Global actors declared in other modules, such as `["DatabaseActor"]`. The generator
  knows `MainActor` and the global actors declared in `sources`; a type marked with another one, `@DatabaseActor`,
  gets a mock that isn't isolated to it, with a comment in the mock, and a warning when its name ends in `Actor`,
  unless it's listed here.

Cuckoo 2's `xcodeproj` table, which read a target's files from the project, is gone. A Cuckoofile that still has
one fails with a message that says which `sources` to write instead. Replace it with globs that cover the
target's folders:

```toml
# Cuckoo 2
[modules.MyApp]
output = "MyAppTests/GeneratedMocks.swift"
testableImports = ["MyApp"]

[modules.MyApp.xcodeproj]
target = "MyApp"
```

```toml
# Cuckoo 3
[modules.MyApp]
output = "MyAppTests/GeneratedMocks.swift"
testableImports = ["MyApp"]
sources = ["MyApp/**/*.swift", "Shared/**/*.swift"]
```

This is the form for running the generator yourself. With the build plugin in an Xcode project, which only
generates the entry named after the test target, name it `[modules.MyAppTests]`; the plugin writes the file
itself, so it needs no `output`:

```toml
# Cuckoo 3, with the build plugin in an Xcode project
[modules.MyAppTests]
testableImports = ["MyApp"]
sources = ["MyApp/**/*.swift", "Shared/**/*.swift"]
```

Globs select files by folder, not by target membership. If a folder also holds files the target doesn't compile,
narrow the glob or list those types in `exclude`. In a package, the build plugin can leave `sources` out instead,
to mock the files of the target.

A mock also overrides the members its type inherits from the other protocols and classes in `sources`. A parent is found
as Swift finds it: in the type's own scope and the enclosing ones, written qualified or through a typealias in
`sources`. A parent found nowhere in `sources`, such as Swift's `Error`, or one named through a typealias declared in
another module, is declared outside them: the mock implements only the requirements that have default implementations,
and says so in a comment. If the mock doesn't conform, add the missing members in extensions in the test target, to
the mock and, for a protocol with associated types, to its `__DefaultImplCaller`, as the comment says; under MainActor default isolation, declare them `nonisolated`. A protocol refining one of the standard library's with requirements of its own, such as
`Identifiable`, `Comparable`, `Codable`, `Sequence` or `RawRepresentable`, gets a mock that doesn't conform: leave it
out with `exclude`, or mock a protocol that doesn't refine it.

### Imports

- term `imports`: Modules the generated file imports, such as `["Foundation"]`.
- term `publicImports`: Modules imported with `public import`, for mocks whose public API uses their types.
  Imports are internal by default in Swift 6.
- term `testableImports`: Modules imported with `@testable import`, which mocks of internal types need. If the
  mocked declarations use `@_spi(Group)`, these imports get the same groups, since a testable import doesn't make
  SPI visible.

The generated file always imports `Cuckoo`.

Where the mocks are public, as those of public types are, an import is `public` only where a public declaration of
the mocks uses the module: Swift warns about a `public import` that none uses, such as a source's `public import
SwiftUI` that only the protocol's concrete type needs. Only the public mocks count, with the members they inherit, not
an internal mock's. A module of the `sources` is public where the mocks name one of its types, also through a typealias
of one, whichever of `imports` and `testableImports` lists it. Foundation, which a source imports publicly, is public
where they name one of its types, such as `Locale` or `Data`, which then don't keep another module public: a
dependency's type named like one of Foundation's needs the dependency in `publicImports`. Another module, such as the SDK's, stays public where
they name a type that neither the standard library, Foundation nor the `sources`' modules declare, which may be that
module's, and every import stays public where a value the declarations name, such as a default argument's, is
unknown. The build plugin passes
every file of the modules it can see. Outside it, only the files `sources` lists are read, so a module that a source
imports publicly stays public where the mocks name a type it may declare in another file.

### Output

- term `output`: Where to write the module's mocks. A path with a file extension is one file; modules with the
  same `output` are joined into it. An existing directory, or a path with no extension, gets one file per source
  file, named after it; source files that share a name get their parent directories in front, such as `A_User`
  and `B_User` for `A/User.swift` and `B/User.swift`. The build plugin replaces `output` with a file in the build
  directory.
- term `filenameFormat`: For a directory `output`, the name of each file, with `{}` where the source file's name
  goes, such as `"{}Mocks"`. It must contain `{}`.

Two modules can't write the same file into one directory, even with names differing only in case: the run fails
and names them, and neither writes it. A directory output keeps the files of sources that were renamed or deleted,
so give the mocks a folder of their own, and clear it when sources move.

### Options

The `[modules.<Name>.options]` table:

- term `keepDocumentation`: Whether mocks keep the mocked declarations' doc comments, `true` by default. Other
  comments are always left out.
- term `protocolsOnly`: Mock protocols only, not classes. `false` by default.
- term `mockPrefix`, `mockSuffix`: Mocks are named `<mockPrefix><Type><mockSuffix>`, `MockGreeter` by default
  (`"Mock"` and `""`). Each may hold letters, digits and underscores; they can't both be empty, and the prefix
  can't start with a digit.
- term `defaultIsolation`: The module's default actor isolation, `"MainActor"` or `"nonisolated"` (the default).
  The generator can't read build settings, so set this when the module builds with
  `.defaultIsolation(MainActor.self)` in SwiftPM, or Xcode's Default Actor Isolation setting: the mocks of types
  that state no isolation are then `@MainActor`, as the types are, and their stubbing proxies stub on the main
  actor, as verification does. A class conforming to `Error` is nonisolated, as Swift makes it. Swift also makes a
  class conforming to an imported protocol that refines `Sendable`, such as `URLSessionDelegate`, nonisolated,
  which the generator can't see: declare it `nonisolated class`. A module type used as a `Set` element or a
  dictionary key in a `nonisolated` or actor protocol needs a nonisolated conformance, `struct Item: nonisolated
  Hashable`, as any implementation of that protocol does.

### Running the generator yourself

The build plugin is the way to run the generator. To run it from the command line, as a pre-build script or
to look at what it writes, build `CuckooGenerator` from a clone of the repository and pass the Cuckoofile:

```sh
swift run --package-path path/to/Cuckoo CuckooGenerator --configuration Cuckoofile.toml --verbose
```

`CuckooGenerator` is an executable target, not a product, so it runs from a clone of a branch, such as `master`;
a release's own manifest declares no generator target, so for a release run the generator inside its
`CuckooGenerator.artifactbundle.zip`.

Outside the plugin nothing passes the generator a target's files, so each module needs its own `sources`, and an
`output`, its own or the top-level one, to write to. `--verbose` prints each module's settings as the generator reads
them.
