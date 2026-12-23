protocol ContainerToken: Token, HasAttributes, HasAccessibility, HasName, HasGenerics, HasMembers, HasInheritance {
    var outerScopeTypealiases: [OuterScopeTypealias] { get }
}

/// A typealias a mock declares for a type of an outer scope, `Model = Feature.Model`, under the `#if`
/// conditions the type is declared in.
struct OuterScopeTypealias: Sendable {
    let declaration: String
    let conditions: [String]

    /// The declaration, inside its `#if` when it has one.
    var source: String {
        let alias = "typealias \(declaration)"
        return conditions.isEmpty ? alias : "#if \(conditions.joined(separator: " && "))\n\(alias)\n#endif"
    }
}

extension ContainerToken {
    /// The members a mock declares, instance members first, then `static` and `class` ones.
    var mockedProperties: [Variable] {
        let variables = members.compactMap { $0 as? Variable }.filter { !$0.isConstant }
        return variables.filter { !$0.isStatic } + variables.filter(\.isStatic)
    }

    var mockedMethods: [Method] {
        let methods = members.compactMap { $0 as? Method }
        return methods.filter { !$0.isStatic } + methods.filter(\.isStatic)
    }

    var mockedSubscripts: [Subscript] {
        let subscripts = members.compactMap { $0 as? Subscript }
        return subscripts.filter { !$0.isStatic } + subscripts.filter(\.isStatic)
    }

    /// A class's initializers are inherited, so only a protocol's are declared.
    var mockedInitializers: [Initializer] {
        isClass ? [] : members.compactMap { $0 as? Initializer }
    }

    /// With a default isolation, a class's mock would inherit its `nonisolated init` as an initializer of
    /// the default actor, which can't override it: it overrides it as nonisolated instead. An override stops the
    /// class's other designated initializers from being inherited, so they're overridden too, as they are. A class
    /// declaring a designated initializer has only its own; otherwise it has its superclass's.
    var nonisolatedInitializerOverrides: [String] {
        guard isClass, GeneratorHelper.defaultIsolation != nil else { return [] }
        let inherited = members.compactMap { $0 as? Initializer }.filter { !$0.isConvenience }
        let own = inherited.filter { ($0.parent?.value as? any HasName)?.fullyQualifiedName == fullyQualifiedName }
        let designated = own.isEmpty ? inherited : own
        guard designated.contains(where: \.isNonisolated) else { return [] }
        return designated.map { initializer in
            let effects = (initializer.signature.throwType == nil ? "" : "try ") + (initializer.signature.asyncType == nil ? "" : "await ")
            let call = effects + "super.init(\(initializer.signature.parameters.map(\.call).joined(separator: ", ")))"
            let modifiers = (initializer.isNonisolated ? "nonisolated " : "") + (initializer.isRequired ? "required" : "override")
            return "\(modifiers) init\(initializer.isOptional ? "?" : "")\(initializer.signature.description) {\n    \(call)\n}"
        }
    }

    /// `, @unchecked Sendable` when the mock subclasses an `@unchecked Sendable` class, which a subclass has
    /// to restate, or nothing.
    var restatedUncheckedSendable: String {
        asClass?.isUncheckedSendable == true || asProtocol?.isSuperclassUncheckedSendable == true ? ", @unchecked Sendable" : ""
    }

    /// A protocol's members name `Self` through this typealias; see `Token.resolvingSelf()`.
    var declaresSelfTypealias: Bool {
        asProtocol.map { !$0.isActor } == true
            && (mockedMethods.contains(where: \.mentionsSelf) || mockedProperties.contains(where: \.mentionsSelf)
                || mockedSubscripts.contains(where: \.mentionsSelf))
    }

}
