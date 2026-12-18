// A non-escaping `@isolated(any)` closure, which `withoutActuallyEscaping` can't take: the mocks record a
// placeholder for it, in a protocol, a class and an associated-type protocol, plain, `@Sendable` and throwing.
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
protocol Runner {
    func run(_ operation: @isolated(any) () async -> Int) async -> Int
    func runSendable(_ operation: @Sendable @isolated(any) () async throws -> Void) async throws
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
class Scheduler {
    init() {}
    func schedule(_ operation: @isolated(any) () async -> Void) async {}
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
protocol Pipeline {
    associatedtype Output
    func process(_ step: @isolated(any) () async -> Output) async -> Output
}
