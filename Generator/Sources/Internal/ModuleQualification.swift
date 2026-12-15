import SwiftParser
import SwiftSyntax

/// Prototype: writes the names a type's members use from its own Swift module as `Module.Name` where another
/// module the mocks may see declares the same name, so a member a mock in another module's file inherits means
/// what it means in its own module.
enum ModuleQualification {
    /// - Parameters:
    ///   - swiftModules: each source file's Swift module, by path.
    ///   - moduleTypes: the top-level types each module declares, as far as the generator knows them.
    /// - Returns: the files, and a warning for each module whose name a type also has, which it leaves as written.
    static func qualifying(_ files: [FileRepresentation], swiftModules: [String: String], moduleTypes: [String: [TopLevelType]]) -> (files: [FileRepresentation], warnings: [String]) {
        let namesByModule = moduleTypes.mapValues { Set($0.map(\.name)) }
        let allNames = namesByModule.values.reduce(into: [String: Int]()) { counts, names in
            for name in names { counts[name, default: 0] += 1 }
        }
        var warnings: [String] = []
        // A module whose name a known type has: `Core.Receipt` would name that type's member.
        let hazardous = Set(namesByModule.keys.filter { allNames[$0] != nil })
        let qualified = files.map { file -> FileRepresentation in
            guard let module = swiftModules[file.file.path.standardRawValue], let own = namesByModule[module] else { return file }
            let clashing = own.filter { (allNames[$0] ?? 0) > 1 }
            guard !clashing.isEmpty else { return file }
            if hazardous.contains(module) {
                warnings.append("module '\(module)' shares its name with a type, so the names \(clashing.sorted()) its members use stay unqualified")
                return file
            }
            return file.replacing(tokens: file.tokens.map { token in
                guard let container = token as? any ContainerToken else { return token }
                // Names the container itself declares, its generic parameters and associated types hide the module's.
                let local = Set(container.members.compactMap { ($0 as? Typealias).map { String($0.alias.prefix { $0 != "<" }) } })
                    .union(container.genericParameters.map(\.name))
                let names = clashing.subtracting(local)
                guard !names.isEmpty else { return token }
                func rewrite(_ text: String, shadowing shadowed: Set<String>) -> String? {
                    let visible = names.subtracting(shadowed)
                    guard !visible.isEmpty else { return nil }
                    var parser = Parser(text)
                    let syntax = TypeSyntax.parse(from: &parser)
                    let rewritten = Qualifier(module: module, names: visible).rewrite(syntax).trimmedDescription
                    return rewritten == syntax.trimmedDescription ? nil : rewritten
                }
                // Constraints are text, as in `T.Element == Receipt`.
                func text(_ text: String) -> String {
                    guard let declaration = Parser.parse(source: "typealias __CuckooType<T> = T where \(text)").statements.first?.item.as(TypeAliasDeclSyntax.self),
                          let clause = declaration.genericWhereClause, !declaration.hasError else { return text }
                    return Qualifier(module: module, names: names).rewrite(clause.requirements).trimmedDescription
                }
                let members = ProtocolDeclaration.rewritingTypes(in: container.members, text: text) { type, shadowed in
                    guard let rewritten = rewrite(type.description, shadowing: shadowed) else { return type }
                    var parser = Parser(rewritten)
                    return ComplexType(syntax: TypeSyntax.parse(from: &parser))
                }
                // What `rewritingTypes` leaves: typealiases, thrown error types and default values.
                func type(_ text: String) -> String { rewrite(text, shadowing: []) ?? text }
                func thrown(_ throwType: ThrowType?) -> ThrowType? {
                    if case .throws(let error?) = throwType { return .throws(type(error)) }
                    return throwType
                }
                func defaults(_ parameters: [MethodParameter]) -> [MethodParameter] {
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
                        genericParameters: signature.genericParameters, parameters: defaults(signature.parameters),
                        asyncType: signature.asyncType, throwType: thrown(signature.throwType),
                        returnType: signature.returnType, whereConstraints: signature.whereConstraints
                    )
                }
                let completed = members.map { member -> any Token in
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
                        variable.effects.typedError = variable.effects.typedError.map(type)
                        return variable
                    case var subscriptDeclaration as Subscript:
                        subscriptDeclaration.throwType = thrown(subscriptDeclaration.throwType)
                        return subscriptDeclaration
                    default:
                        return member
                    }
                }
                return container.replacing(members: completed)
            })
        }
        return (qualified, warnings)
    }

    private final class Qualifier: SyntaxRewriter {
        let module: String
        let names: Set<String>
        init(module: String, names: Set<String>) {
            self.module = module
            self.names = names
            super.init()
        }
        override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
            guard names.contains(node.name.text) else { return super.visit(node) }
            let arguments = node.genericArgumentClause.map { rewrite($0).cast(GenericArgumentClauseSyntax.self) }
            let member = MemberTypeSyntax(
                baseType: IdentifierTypeSyntax(name: .identifier(module)),
                name: node.name,
                genericArgumentClause: arguments
            )
            return TypeSyntax(member.with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia))
        }
    }

    /// Qualifies a type's name where an expression uses it, as `Receipt(total: 0)`, but not a member's, `.Receipt`.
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
