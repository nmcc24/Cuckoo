// A protocol with an associated type refining one declared outside the sources: its mock says to add the missing
// members to the mock, its stub and its __DefaultImplCaller, and doing so compiles.
protocol Labeled: CustomStringConvertible {
    associatedtype Value
    var value: Value { get }
}

extension MockLabeled {
    var description: String { "mock" }
}

extension LabeledStub {
    var description: String { "stub" }
}

extension MockLabeled.__DefaultImplCaller {
    var description: String { "caller" }
}
