import SwiftParser
import SwiftSyntax

/// Writes a type name in the members of a module's protocols and classes as `Module.Name` where another module
/// the generator knows declares a top-level type of the same name. A mock in another module's file that inherits
/// such a member then names the type the member's own module means, not the one the file imports by name.
enum ModuleQualification {
    /// - Parameters:
    ///   - swiftModules: each source file's Swift module, by its standardized path.
    ///   - moduleTypes: the top-level types each module declares, as far as the generator reads them.
    ///   - nominalTypes: the sources' types by qualified name: a name an enclosing scope declares means that type.
    /// - Returns: the files, and a warning for each module that has a clashing name but declares a type of its own
    ///   name, which hides the module's name: its members stay as written.
    static func qualifying(
        _ files: [FileRepresentation],
        swiftModules: [String: String],
        moduleTypes: [String: [TopLevelType]],
        nominalTypes: Set<String>
    ) -> (files: [FileRepresentation], warnings: [String]) {
        let namesByModule = moduleTypes.mapValues { Set($0.map(\.name)) }
        // The names more than one module declares.
        let clashingNames = namesByModule.values.reduce(into: [String: Int]()) { counts, names in
            for name in names { counts[name, default: 0] += 1 }
        }.filter { $0.value > 1 }.keys
        guard !clashingNames.isEmpty else { return (files, []) }
        let clashing = Set(clashingNames)
        var warned: Set<String> = []
        var warnings: [String] = []
        let qualified = files.map { file -> FileRepresentation in
            guard let module = swiftModules[file.file.path.standardRawValue],
                  let own = namesByModule[module]?.intersection(clashing), !own.isEmpty else { return file }
            // `Core.Receipt` would name a member of the type `Core`, wherever one is declared.
            if namesByModule.values.contains(where: { $0.contains(module) }) {
                if warned.insert(module).inserted {
                    warnings.append("the module '\(module)' declares \(own.sorted().map { "'\($0)'" }.joined(separator: ", ")), as another module does, and a type is named '\(module)' too, so its members name them unqualified: a mock in another module's file that inherits one may not compile")
                }
                return file
            }
            return file.replacing(tokens: file.tokens.map { token in
                guard let container = token as? any ContainerToken else { return token }
                return qualifying(container, names: own.subtracting(localNames(of: container, nominalTypes: nominalTypes)), module: module)
            })
        }
        return (qualified, warnings)
    }

    /// The names that mean something else than the module's type inside `container`: its generic parameters and
    /// associated types, its typealiases, and the types it or an enclosing scope declares.
    private static func localNames(of container: any ContainerToken, nominalTypes: Set<String>) -> Set<String> {
        let scopes = container.fullyQualifiedName.split(separator: ".").map(String.init)
        let nested = nominalTypes.compactMap { type -> String? in
            let components = type.split(separator: ".").map(String.init)
            guard components.count > 1, scopes.starts(with: components.dropLast()) else { return nil }
            return components.last
        }
        return Set(container.members.compactMap { ($0 as? Typealias).map { String($0.alias.prefix { $0 != "<" }) } })
            .union(container.genericParameters.map(\.name))
            .union(nested)
    }

    private static func qualifying(_ container: any ContainerToken, names: Set<String>, module: String) -> any Token {
        guard !names.isEmpty else { return container }
        func type(_ text: String, shadowing shadowed: Set<String> = []) -> String {
            let visible = names.subtracting(shadowed)
            guard !visible.isEmpty else { return text }
            var parser = Parser(text)
            let syntax = TypeSyntax.parse(from: &parser)
            let rewritten = TypeQualifier(module: module, names: visible).rewrite(syntax).trimmedDescription
            return rewritten == syntax.trimmedDescription ? text : rewritten
        }
        // Constraints are text, as in `T.Element == Receipt`.
        func constraint(_ text: String) -> String {
            guard let declaration = Parser.parse(source: "typealias __CuckooType<T> = T where \(text)").statements.first?.item.as(TypeAliasDeclSyntax.self),
                  let clause = declaration.genericWhereClause, !declaration.hasError else { return text }
            return TypeQualifier(module: module, names: names).rewrite(clause.requirements).trimmedDescription
        }
        func thrown(_ throwType: ThrowType?) -> ThrowType? {
            guard case .throws(let error?) = throwType else { return throwType }
            return .throws(type(error))
        }
        // A class's override repeats its default values, as `= Receipt(total: 0)`.
        func defaultValues(_ parameters: [MethodParameter]) -> [MethodParameter] {
            parameters.map { parameter in
                var parameter = parameter
                parameter.defaultValue = parameter.defaultValue.map { value in
                    var parser = Parser(value)
                    return ExpressionQualifier(module: module, names: names).rewrite(ExprSyntax.parse(from: &parser)).trimmedDescription
                }
                return parameter
            }
        }
        func signature(_ signature: Method.Signature) -> Method.Signature {
            Method.Signature(
                genericParameters: signature.genericParameters,
                parameters: defaultValues(signature.parameters),
                asyncType: signature.asyncType,
                throwType: thrown(signature.throwType),
                returnType: signature.returnType,
                whereConstraints: signature.whereConstraints
            )
        }
        let members = ProtocolDeclaration.rewritingTypes(in: container.members, text: constraint) { complexType, shadowed in
            let rewritten = type(complexType.description, shadowing: shadowed)
            guard rewritten != complexType.description else { return complexType }
            var parser = Parser(rewritten)
            return ComplexType(syntax: TypeSyntax.parse(from: &parser))
        }
        .map { member -> any Token in
            switch member {
            case let alias as Typealias:
                var rewritten = Typealias(parent: alias.parent, alias: alias.alias, original: type(alias.original))
                rewritten.isPublic = alias.isPublic
                return rewritten
            case var method as Method:
                method.signature = signature(method.signature)
                return method
            case var initializer as Initializer:
                initializer.signature = signature(initializer.signature)
                return initializer
            case var variable as Variable:
                variable.effects.typedError = variable.effects.typedError.map { type($0) }
                return variable
            case var subscriptDeclaration as Subscript:
                subscriptDeclaration.throwType = thrown(subscriptDeclaration.throwType)
                return subscriptDeclaration
            default:
                return member
            }
        }
        return container.replacing(members: members)
    }

    /// Writes each of `names` where it starts a type, `Receipt` or `Receipt.Line`, as `module.Receipt`.
    private final class TypeQualifier: SyntaxRewriter {
        let module: String
        let names: Set<String>

        init(module: String, names: Set<String>) {
            self.module = module
            self.names = names
            super.init()
        }

        override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
            guard names.contains(node.name.text) else { return super.visit(node) }
            // `Box<Receipt>`: the arguments name the module's types too.
            let arguments = node.genericArgumentClause.map { rewrite($0).cast(GenericArgumentClauseSyntax.self) }
            let member = MemberTypeSyntax(
                baseType: IdentifierTypeSyntax(name: .identifier(module)),
                name: node.name.trimmed,
                genericArgumentClause: arguments
            )
            return TypeSyntax(member.with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia))
        }
    }

    /// Writes each of `names` where an expression starts with it, `Receipt(total: 0)` or `Receipt.empty`, as
    /// `module.Receipt`, but not a member of that name, as in `.Receipt` or `value.Receipt`.
    private final class ExpressionQualifier: SyntaxRewriter {
        let module: String
        let names: Set<String>

        init(module: String, names: Set<String>) {
            self.module = module
            self.names = names
            super.init()
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> ExprSyntax {
            guard names.contains(node.baseName.text), node.parent?.as(MemberAccessExprSyntax.self)?.declName.id != node.id else {
                return super.visit(node)
            }
            let access = MemberAccessExprSyntax(base: DeclReferenceExprSyntax(baseName: .identifier(module)), declName: node.trimmed)
            return ExprSyntax(access.with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia))
        }
    }
}
