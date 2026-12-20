import Cuckoo

// Requirements available only from some platform version in a protocol with associated types, whose type eraser
// forwards each one to the default implementation without naming it in its initializer: every member kind, with and
// without the associated types, and closure parameters whose function types need a newer runtime, a typed throw and a
// `sending` result, `nonmutating` setters, whose copy of the default implementation mustn't warn, and a `mutating`
// method, which the eraser can't call on its copy. The matrix builds for macOS 14, so a member that loses its
// availability doesn't compile.
enum Failure: Error { case failed }

protocol Converting {
    associatedtype Input
    associatedtype Output

    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    var latest: Output { get set }
    @available(macOS, introduced: 15)
    @available(iOS, introduced: 18)
    @available(tvOS, introduced: 18)
    @available(watchOS, introduced: 11)
    var count: Int { get set }
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    var implicitOutput: Output! { get set }
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    var name: String { get async throws(Failure) }
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    subscript(index: Int) -> Output { get set }
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    subscript(key key: String) -> Int { get }
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    func convert(_ input: Input, using convert: @escaping @Sendable (Input) async throws -> sending Output?) async throws -> Output
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    func retry(_ operation: @escaping () throws(Failure) -> Int) -> Int
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    func map<T>(_ value: T, _ transform: (T, Input) -> sending Output) -> Output
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    func fail() throws(Failure)
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    func perform(_ body: () throws -> Void) rethrows
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    static func make() -> Int
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    var maybe: Output? { get nonmutating set }
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    subscript(maybe index: Int) -> Output? { get nonmutating set }
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    func load(_ input: Input) throws(Failure) -> Output
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
    mutating func bump()
    func plain() -> Int
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
struct Converter: Converting {
    var latest = 0
    var count = 0
    var implicitOutput: Int! = 0
    var name: String { get async throws(Failure) { "converter" } }
    subscript(index: Int) -> Int {
        get { latest }
        set { latest = newValue }
    }
    subscript(key key: String) -> Int { key.count }
    func convert(_ input: String, using convert: @escaping @Sendable (String) async throws -> sending Int?) async throws -> Int {
        try await convert(input) ?? 0
    }
    func retry(_ operation: @escaping () throws(Failure) -> Int) -> Int { (try? operation()) ?? 0 }
    func map<T>(_ value: T, _ transform: (T, String) -> sending Int) -> Int { transform(value, "") }
    func fail() throws(Failure) {}
    func perform(_ body: () throws -> Void) rethrows { try body() }
    static func make() -> Int { 0 }
    var maybe: Int? {
        get { nil }
        nonmutating set {}
    }
    subscript(maybe index: Int) -> Int? {
        get { nil }
        nonmutating set {}
    }
    func load(_ input: String) throws(Failure) -> Int { input.count }
    mutating func bump() { count += 1 }
    func plain() -> Int { 1 }
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
func useAvailableAssociatedTypeRequirements() async throws {
    let mock = MockConverting<String, Int>()
    mock.enableDefaultImplementation(Converter())
    _ = try await mock.convert("a") { _ in 1 }
    _ = mock.retry { 1 }
    _ = mock.map(1) { _, _ in 2 }
    mock.latest = 3
    mock.implicitOutput = 6
    mock.count = 4
    mock[0] = 5
    _ = mock[key: "k"]
    _ = try await mock.name
    mock.maybe = 7
    mock[maybe: 0] = 8
    _ = try mock.load("l")
    mock.bump()
    _ = mock.plain()
}
