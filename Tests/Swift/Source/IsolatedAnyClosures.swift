/// A non-escaping `@isolated(any)` closure, which the mock records as a placeholder.
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
protocol IsolatedAnyRunner {
    func run(_ operation: @isolated(any) () async -> Int) async -> Int
}
