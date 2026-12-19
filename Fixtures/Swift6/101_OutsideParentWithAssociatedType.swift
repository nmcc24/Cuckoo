// A protocol with an associated type refining one declared outside the sources: its mock says to add the missing
// members to the mock and its __DefaultImplCaller, and doing so compiles. The members are nonisolated, as
// the conformances are under MainActor default isolation.
protocol Labeled: CustomStringConvertible {
    associatedtype Value
    var value: Value { get }
}

extension MockLabeled {
    nonisolated var description: String { "mock" }
}

extension MockLabeled.__DefaultImplCaller {
    nonisolated var description: String { "caller" }
}
