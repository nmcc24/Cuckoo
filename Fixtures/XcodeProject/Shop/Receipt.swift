// Core declares a `Receipt` too. Shop Tests mocks both modules, and neither file is in its Cuckoofile entry's
// `sources`. Shop.swift imports Core, so Shop's mocks import Core as well and must import Shop's `Receipt` by name.
struct Receipt: Equatable {
    let code: String
}
