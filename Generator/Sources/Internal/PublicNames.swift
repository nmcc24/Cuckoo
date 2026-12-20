import SwiftParser
import SwiftSyntax

/// The names that the public declarations of generated code use, which decide what it must import publicly: Swift
/// warns about a `public import` of a module that no public declaration or inlinable code uses, and it counts a
/// module as used once any of them names one of its declarations, through any import of the module.
///
/// A declaration's signature counts, with its attributes, generic clauses, inherited types and initial and default
/// values, but not the bodies of its functions and accessors, unless it's inlinable. A member counts only if it and
/// every type around it are public or open.
struct PublicNames: Equatable {
    /// Whether the code has a public declaration at all.
    var hasPublicDeclarations = false
    /// The names written as types or custom attributes, and the first component of a qualified type, such as
    /// `Cuckoo` in `Cuckoo.ProtocolMock` or `Cuckoo::ProtocolMock`.
    var types: Set<String> = []
    /// The names that expressions refer to, without the members they access: `Cuckoo` in
    /// `Cuckoo.MockManager.preconfiguredManager`.
    var values: Set<String> = []
    /// The types and typealiases the code declares at the top level. The names a declaration declares inside, its
    /// generic parameters and member types, mean those only inside it, where they're left out of ``types`` and
    /// ``values``.
    var declared: Set<String> = []

    init() {}

    init(in source: String) {
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        self = visitor.names
    }

    private final class Visitor: SyntaxAnyVisitor {
        var names = PublicNames()
        /// For each enclosing declaration: whether it's public as far as the declarations around it let it be,
        /// whether it or one around it is inlinable, and the names it declares inside.
        private var scopes: [(isPublic: Bool, isInlinable: Bool, localNames: Set<String>)] = []

        override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
            let scope = scopes.last ?? (isPublic: true, isInlinable: false, localNames: [])
            if let declaration = node.asProtocol((any DeclSyntaxProtocol).self) {
                if scopes.isEmpty, let name = Self.declaredName(of: node) {
                    names.declared.insert(name)
                }
                // In an inlinable body, a local declaration is as public as the body.
                let isPublic = scope.isPublic && (scope.isInlinable || Self.isPublic(declaration, enclosingIsPublic: scope.isPublic))
                if isPublic && declaration.asProtocol((any WithModifiersSyntax).self) != nil && !node.is(ExtensionDeclSyntax.self) {
                    names.hasPublicDeclarations = true
                }
                scopes.append((isPublic, scope.isInlinable || Self.isInlinable(declaration), Self.localNames(of: node)))
                return .visitChildren
            }
            // A body isn't part of the interface, unless its declaration is inlinable.
            if node.is(CodeBlockSyntax.self) || (node.is(CodeBlockItemListSyntax.self) && node.parent?.is(AccessorBlockSyntax.self) == true) {
                return scope.isPublic && scope.isInlinable ? .visitChildren : .skipChildren
            }
            // An `#if` condition, `canImport(UIKit)`, names no declarations.
            if let clause = node.parent?.as(IfConfigClauseSyntax.self), clause.condition?.id == node.id {
                return .skipChildren
            }
            guard scope.isPublic else { return .visitChildren }
            if let attribute = node.as(AttributeSyntax.self) {
                // The arguments, as in `@available(iOS 17, *)`, name no declarations.
                if let name = attribute.attributeName.as(IdentifierTypeSyntax.self) {
                    insert(name.name.text, into: \.types)
                }
                return .skipChildren
            }
            // A module selector, `Core::Receipt`, names its module first, as `Core.Receipt` does.
            if let type = node.as(IdentifierTypeSyntax.self) {
                insert(type.moduleSelector?.moduleName.text ?? type.name.text, into: \.types)
            } else if let reference = node.as(DeclReferenceExprSyntax.self),
                      node.parent?.as(MemberAccessExprSyntax.self)?.declName.id != reference.id {
                insert(reference.moduleSelector?.moduleName.text ?? reference.baseName.text, into: \.values)
            }
            return .visitChildren
        }

        override func visitAnyPost(_ node: Syntax) {
            if node.asProtocol((any DeclSyntaxProtocol).self) != nil {
                scopes.removeLast()
            }
        }

        /// Adds `name` unless a declaration around it declares it inside, which it then means.
        private func insert(_ name: String, into names: WritableKeyPath<PublicNames, Set<String>>) {
            guard !scopes.contains(where: { $0.localNames.contains(name) }) else { return }
            self.names[keyPath: names].insert(name)
        }

        private static func declaredName(of node: Syntax) -> String? {
            if let node = node.as(StructDeclSyntax.self) { return node.name.text }
            if let node = node.as(ClassDeclSyntax.self) { return node.name.text }
            if let node = node.as(EnumDeclSyntax.self) { return node.name.text }
            if let node = node.as(ActorDeclSyntax.self) { return node.name.text }
            if let node = node.as(ProtocolDeclSyntax.self) { return node.name.text }
            if let node = node.as(TypeAliasDeclSyntax.self) { return node.name.text }
            if let node = node.as(AssociatedTypeDeclSyntax.self) { return node.name.text }
            return nil
        }

        /// The names a declaration declares inside: its generic parameters, and its member types and typealiases,
        /// also under `#if`.
        private static func localNames(of node: Syntax) -> Set<String> {
            var names = Set((node.asProtocol((any WithGenericParametersSyntax).self)?.genericParameterClause?.parameters ?? []).map(\.name.text))
            func collect(_ members: MemberBlockItemListSyntax) {
                for member in members {
                    if let ifConfig = member.decl.as(IfConfigDeclSyntax.self) {
                        for clause in ifConfig.clauses {
                            if case .decls(let decls) = clause.elements { collect(decls) }
                        }
                    } else if let name = declaredName(of: Syntax(member.decl)) {
                        names.insert(name)
                    }
                }
            }
            if let members = node.asProtocol((any DeclGroupSyntax).self)?.memberBlock.members {
                collect(members)
            }
            return names
        }

        /// Whether a declaration in a public context is public too: its own access level says so, or it has none and
        /// takes its context's, as an accessor, an enum case or an extension does.
        private static func isPublic(_ declaration: some DeclSyntaxProtocol, enclosingIsPublic: Bool) -> Bool {
            guard let modifiers = declaration.asProtocol((any WithModifiersSyntax).self)?.modifiers else { return enclosingIsPublic }
            if attributeNames(of: declaration).contains("usableFromInline") { return true }
            let levels = modifiers.map(\.name.tokenKind)
            if levels.contains(.keyword(.public)) || levels.contains(.keyword(.open)) { return true }
            let restricted: [TokenKind] = [.keyword(.internal), .keyword(.private), .keyword(.fileprivate), .keyword(.package)]
            if levels.contains(where: restricted.contains) { return false }
            // An extension's members may be public whatever it says, as far as the type it extends is.
            return declaration.is(ExtensionDeclSyntax.self) || declaration.is(EnumCaseDeclSyntax.self) ? enclosingIsPublic : false
        }

        private static func isInlinable(_ declaration: some DeclSyntaxProtocol) -> Bool {
            !attributeNames(of: declaration).isDisjoint(with: ["inlinable", "_alwaysEmitIntoClient", "_transparent"])
        }

        private static func attributeNames(of declaration: some DeclSyntaxProtocol) -> Set<String> {
            Set((declaration.asProtocol((any WithAttributesSyntax).self)?.attributes ?? []).compactMap { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription })
        }
    }
}
