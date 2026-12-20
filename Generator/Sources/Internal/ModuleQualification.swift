import SwiftParser
import SwiftSyntax

/// Writes the type names of what a type inherits from another Swift module as `Module::Name` where the inheriting
/// type's module would read the name as another type: a mock in that module's file, which imports the module's own
/// type of the name, then names the type the member's module means. Only such inherited copies change: a module's
/// own mocks, and a module that reads the names as their declaring module does, keep them as written.
struct ModuleQualification: Sendable {
    /// The Swift module of each class and protocol, by qualified name; a name two modules declare has none.
    private let moduleByDeclaration: [String: String]
    /// The top-level type names each module declares, as far as the generator reads them.
    private let namesByModule: [String: Set<String>]
    /// The modules each module's files import.
    private let importsByModule: [String: Set<String>]
    /// The names a module reads as another module's type, each with the module meant, by the module whose text
    /// names them and the module reading it: only for a module that sees the other through its imports.
    private let misread: [Pair: [String: String]]
    /// The names each scope of the sources declares, by its qualified name: a scope's own names hide a module's.
    private let nestedNames: [String: Set<String>]
    /// The modules whose name isn't an identifier, which can't select a type's module: an Xcode target's name can
    /// have a space.
    private let unwritableModules: Set<String>
    /// A warning for each such module that declares a name another module declares too: what inherits from it
    /// keeps the name as written.
    let warnings: [String]

    /// - Parameters:
    ///   - swiftModules: each source file's Swift module, by its standardized path.
    ///   - moduleTypes: the top-level types each module declares.
    ///   - nominalTypes: the sources' types by qualified name.
    init(files: [FileRepresentation] = [], swiftModules: [String: String] = [:], moduleTypes: [String: [TopLevelType]] = [:], nominalTypes: Set<String> = []) {
        var modules: [String: String?] = [:]
        var imports: [String: Set<String>] = [:]
        for file in files {
            guard let module = swiftModules[file.file.path.standardRawValue] else { continue }
            imports[module, default: []].formUnion(file.imports.map(\.module))
            for case let token as any Token & HasName in file.tokens where token.isClass || token.isProtocol {
                let name = token.fullyQualifiedName
                if let existing = modules[name], existing != module {
                    modules[name] = .some(nil)
                } else {
                    modules[name] = module
                }
            }
        }
        moduleByDeclaration = modules.compactMapValues { $0 }
        namesByModule = moduleTypes.mapValues { Set($0.map(\.name)) }
        importsByModule = imports
        nestedNames = nominalTypes.reduce(into: [:]) { names, type in
            guard let dot = type.lastIndex(of: ".") else { return }
            names[String(type[..<dot]), default: []].insert(String(type[type.index(after: dot)...]))
        }
        let namesByModule = self.namesByModule
        let unwritable = Set(namesByModule.keys.filter { !Self.isIdentifier($0) })
        unwritableModules = unwritable
        // The modules each module sees through its imports, theirs included.
        let visible = imports.keys.reduce(into: [String: Set<String>]()) { visible, module in
            var seen: Set<String> = []
            var pending = Array(imports[module] ?? [])
            while let next = pending.popLast() {
                guard seen.insert(next).inserted else { continue }
                pending += imports[next] ?? []
            }
            visible[module] = seen
        }
        var misread: [Pair: [String: String]] = [:]
        for (child, seen) in visible {
            for module in seen where imports[module] != nil && module != child {
                let names = Self.misreadNames(from: module, in: child, namesByModule: namesByModule, imports: imports, visible: visible, unwritable: unwritable)
                if !names.isEmpty {
                    misread[Pair(module: module, child: child)] = names
                }
            }
        }
        self.misread = misread
        warnings = unwritable.sorted().compactMap { module in
            let shared = (namesByModule[module] ?? []).filter { name in
                namesByModule.contains { $0.key != module && $0.value.contains(name) }
            }
            guard !shared.isEmpty else { return nil }
            return "the module name '\(module)' isn't an identifier, so the members a type of another module inherits from it name \(shared.sorted().map { "'\($0)'" }.joined(separator: ", ")) as written, which another module also declares: that type's mock may not compile"
        }
    }

    /// The module of the class or protocol with the qualified name.
    func module(of qualifiedName: String) -> String? {
        moduleByDeclaration[qualifiedName]
    }

    private struct Pair: Hashable, Sendable {
        let module: String
        let child: String
    }

    /// The names that `child`'s module reads as another type than `module`'s text means, each with the module
    /// that declares the meant type: `module` itself, or else the one module it sees through its imports that
    /// does, as a parent protocol's in `Kit` that `module` refines. `child` reads it otherwise where it declares
    /// the name too, or another of its imports does.
    private static func misreadNames(
        from module: String,
        in child: String,
        namesByModule: [String: Set<String>],
        imports: [String: Set<String>],
        visible: [String: Set<String>],
        unwritable: Set<String>
    ) -> [String: String] {
        let childImports = imports[child] ?? []
        let candidates = (namesByModule[child] ?? []).union(childImports.flatMap { namesByModule[$0] ?? [] })
        var result: [String: String] = [:]
        for name in candidates {
            let declaring: String
            if namesByModule[module]?.contains(name) == true {
                declaring = module
            } else {
                let seen = (visible[module] ?? []).filter { namesByModule[$0]?.contains(name) == true }
                guard seen.count == 1, let only = seen.first else { continue }
                declaring = only
            }
            guard declaring != child, !unwritable.contains(declaring) else { continue }
            let readsOtherwise = namesByModule[child]?.contains(name) == true
                || childImports.contains { $0 != declaring && namesByModule[$0]?.contains(name) == true }
            if readsOtherwise {
                result[name] = declaring
            }
        }
        return result
    }

    /// `parent`, merged with what it inherits, as `child` inherits it: each of its members, associated types,
    /// constraints and typealiases with the names `child`'s module misreads qualified.
    /// - Parameters:
    ///   - childModule: the inheriting type's module.
    ///   - shadowed: the names the inheriting type sees from elsewhere, as its parents' associated types.
    func qualifying(_ parent: any Token, in childModule: String, shadowing shadowed: Set<String>) -> any Token {
        guard let container = parent as? any ContainerToken else { return parent }
        let qualifier = Qualifier(names: misreadNames(in: container.fullyQualifiedName, by: childModule, shadowing: shadowed))
        var qualified: any ContainerToken = container.replacing(
            members: qualifying(container.members, in: childModule, shadowing: shadowed, scope: container.fullyQualifiedName)
        )
        if !qualifier.isEmpty, var protocolDeclaration = qualified as? ProtocolDeclaration {
            protocolDeclaration.associatedTypes = protocolDeclaration.associatedTypes.map(qualifier.qualifying)
            protocolDeclaration.primaryAssociatedTypes = protocolDeclaration.primaryAssociatedTypes.map(qualifier.qualifying)
            protocolDeclaration.genericRequirements = protocolDeclaration.genericRequirements.map { qualifier.constraint($0, shadowing: []) }
            protocolDeclaration.whereRequirements = protocolDeclaration.whereRequirements.map { qualifier.constraint($0, shadowing: []) }
            qualified = protocolDeclaration
        }
        return qualified
    }

    /// `members` as a type of `childModule` inherits them, each read from the scope that declares it, or else from
    /// `scope`: also the members a superclass hides a requirement with, which are compared with the requirement.
    func qualifying(_ members: [any Token], in childModule: String, shadowing shadowed: Set<String>, scope: String? = nil) -> [any Token] {
        var cache: [String: Qualifier] = [:]
        return members.map { member in
            guard let declaring = (member.parent?.value as? any HasName)?.fullyQualifiedName ?? scope else { return member }
            let qualifier = cache[declaring] ?? Qualifier(names: misreadNames(in: declaring, by: childModule, shadowing: shadowed))
            cache[declaring] = qualifier
            return qualifier.isEmpty ? member : qualifier.qualifying(member)
        }
    }

    /// The names the text of the declaration `scope` uses that `childModule` reads as another type, with the
    /// modules they're selected from. A name the scope, or one enclosing it, declares means that type.
    private func misreadNames(in scope: String, by childModule: String, shadowing shadowed: Set<String>) -> [String: String] {
        guard let module = module(of: scope), var names = misread[Pair(module: module, child: childModule)] else { return [:] }
        var components = scope.split(separator: ".").map(String.init)
        while !components.isEmpty {
            for name in nestedNames[components.joined(separator: ".")] ?? [] { names[name] = nil }
            components.removeLast()
        }
        for name in shadowed { names[name] = nil }
        return names
    }

    private static func isIdentifier(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter || first == "_" else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// Rewrites types, constraints and expressions with each of `names` qualified by its module.
    private struct Qualifier {
        let names: [String: String]

        var isEmpty: Bool { names.isEmpty }

        /// Whether `text` may use one of the names, which a look at its words tells without parsing it.
        private func mayUse(_ text: String, shadowing shadowed: Set<String>) -> Bool {
            text.split { !($0.isLetter || $0.isNumber || $0 == "_") }.contains { word in
                names[String(word)] != nil && !shadowed.contains(String(word))
            }
        }

        private func visible(shadowing shadowed: Set<String>) -> [String: String] {
            names.filter { !shadowed.contains($0.key) }
        }

        func type(_ text: String, shadowing shadowed: Set<String> = []) -> String {
            guard mayUse(text, shadowing: shadowed) else { return text }
            var parser = Parser(text)
            let syntax = TypeSyntax.parse(from: &parser)
            guard !syntax.hasError, syntax.trimmedDescription == text.trimmedSpaces else { return text }
            return TypeQualifier(visible(shadowing: shadowed)).rewrite(syntax).trimmedDescription
        }

        func type(_ type: ComplexType, shadowing shadowed: Set<String>) -> ComplexType {
            let rewritten = self.type(type.description, shadowing: shadowed)
            guard rewritten != type.description else { return type }
            var parser = Parser(rewritten)
            return ComplexType(syntax: TypeSyntax.parse(from: &parser))
        }

        /// A constraint is text, as in `T.Element == Receipt`.
        func constraint(_ text: String, shadowing shadowed: Set<String>) -> String {
            guard mayUse(text, shadowing: shadowed),
                  let declaration = Parser.parse(source: "typealias __CuckooType<T> = T where \(text)").statements.first?.item.as(TypeAliasDeclSyntax.self),
                  let clause = declaration.genericWhereClause, !declaration.hasError else { return text }
            return TypeQualifier(visible(shadowing: shadowed)).rewrite(clause.requirements).trimmedDescription
        }

        /// A default value, as an override repeats it: `Receipt(total: 0)`.
        func expression(_ text: String, shadowing shadowed: Set<String>) -> String {
            guard mayUse(text, shadowing: shadowed) else { return text }
            var parser = Parser(text)
            let syntax = ExprSyntax.parse(from: &parser)
            guard !syntax.hasError, syntax.trimmedDescription == text.trimmedSpaces else { return text }
            return ExpressionQualifier(visible(shadowing: shadowed)).rewrite(syntax).trimmedDescription
        }

        func qualifying(_ generic: GenericParameter) -> GenericParameter {
            var rewritten = GenericParameter(name: generic.name, inheritedTypes: generic.inheritedTypes.map { type($0) }, kind: generic.kind)
            rewritten.condition = generic.condition
            return rewritten
        }

        private func parameters(_ parameters: [MethodParameter], shadowing shadowed: Set<String>) -> [MethodParameter] {
            parameters.map { parameter in
                var parameter = parameter
                parameter.type = type(parameter.type, shadowing: shadowed)
                parameter.variadicElement = parameter.variadicElement.map { type($0, shadowing: shadowed) }
                parameter.defaultValue = parameter.defaultValue.map { expression($0, shadowing: shadowed) }
                return parameter
            }
        }

        private func thrown(_ throwType: ThrowType?, shadowing shadowed: Set<String>) -> ThrowType? {
            guard case .throws(let error?) = throwType else { return throwType }
            return .throws(type(error, shadowing: shadowed))
        }

        private func signature(_ signature: Method.Signature) -> Method.Signature {
            let shadowed = Set(signature.genericParameters.map(\.name))
            return Method.Signature(
                genericParameters: signature.genericParameters.map { generic in
                    var rewritten = GenericParameter(name: generic.name, inheritedTypes: generic.inheritedTypes.map { type($0, shadowing: shadowed) }, kind: generic.kind)
                    rewritten.condition = generic.condition
                    return rewritten
                },
                parameters: parameters(signature.parameters, shadowing: shadowed),
                asyncType: signature.asyncType,
                throwType: thrown(signature.throwType, shadowing: shadowed),
                returnType: signature.returnType.map { type($0, shadowing: shadowed) },
                whereConstraints: signature.whereConstraints.map { constraint($0, shadowing: shadowed) }
            )
        }

        func qualifying(_ member: any Token) -> any Token {
            switch member {
            case var method as Method:
                method.signature = signature(method.signature)
                return method
            case var initializer as Initializer:
                initializer.signature = signature(initializer.signature)
                return initializer
            case var variable as Variable:
                variable.type = type(variable.type, shadowing: [])
                variable.effects.typedError = variable.effects.typedError.map { type($0) }
                return variable
            case var subscriptDeclaration as Subscript:
                let shadowed = Set(subscriptDeclaration.genericParameters.map(\.name))
                subscriptDeclaration.genericParameters = subscriptDeclaration.genericParameters.map { generic in
                    var rewritten = GenericParameter(name: generic.name, inheritedTypes: generic.inheritedTypes.map { type($0, shadowing: shadowed) }, kind: generic.kind)
                    rewritten.condition = generic.condition
                    return rewritten
                }
                subscriptDeclaration.parameters = parameters(subscriptDeclaration.parameters, shadowing: shadowed)
                subscriptDeclaration.returnType = type(subscriptDeclaration.returnType, shadowing: shadowed)
                subscriptDeclaration.whereConstraints = subscriptDeclaration.whereConstraints.map { constraint($0, shadowing: shadowed) }
                subscriptDeclaration.throwType = thrown(subscriptDeclaration.throwType, shadowing: shadowed)
                return subscriptDeclaration
            case let alias as Typealias:
                // A generic typealias's parameters, `Pair<T>`, shadow the names.
                let parameters = alias.alias.drop { $0 != "<" }.dropFirst().dropLast()
                    .split(separator: ",").map { parameter in
                        // `each T` and `let N: Int` declare `T` and `N`.
                        String(parameter.prefix { $0 != ":" }.trimmedSpaces.split(separator: " ").last ?? "")
                    }
                var rewritten = Typealias(parent: alias.parent, alias: alias.alias, original: type(alias.original, shadowing: Set(parameters)))
                rewritten.isPublic = alias.isPublic
                return rewritten
            default:
                return member
            }
        }
    }

    /// Writes each of `names` where it starts a type, `Receipt` or `Receipt.Line`, as `Module::Receipt`. A module
    /// selector names the module even where a type has its name, as SwiftUI's `Settings` does a `Settings` module's.
    private final class TypeQualifier: SyntaxRewriter {
        let names: [String: String]

        init(_ names: [String: String]) {
            self.names = names
            super.init()
        }

        override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
            guard node.moduleSelector == nil, let module = names[node.name.text] else { return super.visit(node) }
            // `Box<Receipt>`: the arguments name the module's types too.
            var qualified = node
            qualified.genericArgumentClause = node.genericArgumentClause.map { rewrite($0).cast(GenericArgumentClauseSyntax.self) }
            qualified.moduleSelector = ModuleSelectorSyntax(moduleName: .identifier(module))
            qualified.name = node.name.trimmed
            return TypeSyntax(qualified.with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia))
        }
    }

    /// Writes each of `names` where an expression starts with it, `Receipt(total: 0)` or `Receipt.empty`, as
    /// `Module::Receipt`, but not a member of that name, as in `.Receipt` or `value.Receipt`. A type written as a
    /// type inside the expression, as `[Receipt]()`, is a type's syntax.
    private final class ExpressionQualifier: SyntaxRewriter {
        let names: [String: String]

        init(_ names: [String: String]) {
            self.names = names
            super.init()
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> ExprSyntax {
            guard node.moduleSelector == nil, let module = names[node.baseName.text],
                  node.parent?.as(MemberAccessExprSyntax.self)?.declName.id != node.id else {
                return super.visit(node)
            }
            var qualified = node
            qualified.moduleSelector = ModuleSelectorSyntax(moduleName: .identifier(module))
            qualified.baseName = node.baseName.trimmed
            return ExprSyntax(qualified.with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia))
        }

        override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
            TypeQualifier(names).rewrite(node).cast(TypeSyntax.self)
        }
    }
}
