/// How a mock's name is built from the mocked type's: `Mock` + `Service` by default.
struct MockNaming: Hashable, Sendable {
    static let `default` = MockNaming(prefix: "Mock", suffix: "")

    /// The naming the mocks being generated use.
    @TaskLocal static var current = MockNaming.default

    let prefix: String
    let suffix: String

    func mockName(of name: String) -> String {
        prefix + name + suffix
    }

    /// The mock's name of a type declared as `name`, which may be backticked; see `HasName.derivedName(_:_:)`.
    func mockName(ofDeclared name: String) -> String {
        Self.derivedName(of: name, prefix: prefix, suffix: suffix)
    }

    /// `prefix + name + suffix`. A backticked `name`, as `` `Type` ``, loses its backticks there, and keeps them only
    /// when the result isn't a plain identifier.
    static func derivedName(of name: String, prefix: String, suffix: String) -> String {
        guard name.hasPrefix("`"), name.hasSuffix("`"), name.count > 1 else { return prefix + name + suffix }
        let derived = prefix + String(name.dropFirst().dropLast()) + suffix
        let isPlainIdentifier = derived.first.map { $0 == "_" || $0.isLetter } == true
            && derived.allSatisfy { $0 == "_" || $0.isLetter || $0.isNumber }
        return isPlainIdentifier ? derived : "`\(derived)`"
    }
}
