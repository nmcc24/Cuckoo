/// What a mock records for a non-escaping `@isolated(any)` closure, which Swift can't make escaping to record it.
///
/// The recorded call and its matchers see this placeholder, so match the argument with `any()`. A `then` closure
/// receives the closure itself, which it can call before it returns. The real or default implementation can't be
/// called with it: stub the member instead.
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
public struct IsolatedAnyClosureArgument: Sendable, Equatable, CustomStringConvertible {
    /// The closure's type, as the mocked declaration spells it.
    public let type: String

    /// Creates the placeholder for a closure of `type`.
    public init(type: String) {
        self.type = type
    }

    /// How failure messages show the argument, such as `<closure @isolated(any) () async -> Int>`.
    public var description: String {
        "<closure \(type)>"
    }
}
