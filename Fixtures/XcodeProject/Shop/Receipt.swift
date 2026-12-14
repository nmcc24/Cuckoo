// Core declares a `Receipt` too. Shop Tests mocks both modules, and neither file is in its Cuckoofile entry's
// `sources`, so each module's mocks must import only their own module for the name to mean the right one.
struct Receipt: Equatable {
    let code: String
}
