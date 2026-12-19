protocol HasName: Token {
    var name: String { get }
}

extension HasName {
    var mockName: String {
        derivedName(MockNaming.current.prefix, MockNaming.current.suffix)
    }

    /// A name the mocks build from the type's, as `__StubbingProxy_Service` or `MockService`. A backticked name,
    /// as `` `Type` ``, loses its backticks there, and keeps them only when the result isn't a plain identifier.
    func derivedName(_ prefix: String, _ suffix: String = "") -> String {
        MockNaming.derivedName(of: name, prefix: prefix, suffix: suffix)
    }

    var fullyQualifiedName: String {
        var names = [name]
        var parent: (any Token)? = parent?.value
        while let p = parent as? any HasName {
            names.insert(p.name, at: 0)
            parent = p.parent?.value
        }
        return names.joined(separator: ".")
    }

}
