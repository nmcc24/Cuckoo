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
    /// `Cuckoo` in `Cuckoo.ProtocolMock`.
    var types: Set<String> = []
    /// The names that expressions refer to, without the members they access: `Cuckoo` in
    /// `Cuckoo.MockManager.preconfiguredManager`.
    var values: Set<String> = []
    /// The names the code declares itself: its types and typealiases, generic parameters and associated types.
    var declared: Set<String> = []

    init() {}

    init(in source: String) {
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        self = visitor.names
    }

    private final class Visitor: SyntaxAnyVisitor {
        var names = PublicNames()
        /// For each enclosing declaration: whether it's public as far as the declarations around it let it be, and
        /// whether it or one around it is inlinable.
        private var scopes: [(isPublic: Bool, isInlinable: Bool)] = []

        override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
            let scope = scopes.last ?? (isPublic: true, isInlinable: false)
            if let declaration = node.asProtocol((any DeclSyntaxProtocol).self) {
                if let name = Self.declaredName(of: node) {
                    names.declared.insert(name)
                }
                let isPublic = scope.isPublic && Self.isPublic(declaration, enclosingIsPublic: scope.isPublic)
                if isPublic && declaration.asProtocol((any WithModifiersSyntax).self) != nil && !node.is(ExtensionDeclSyntax.self) {
                    names.hasPublicDeclarations = true
                }
                scopes.append((isPublic, scope.isInlinable || Self.isInlinable(declaration)))
                return .visitChildren
            }
            if let parameter = node.as(GenericParameterSyntax.self) {
                names.declared.insert(parameter.name.text)
            }
            // A body isn't part of the interface, unless its declaration is inlinable.
            if node.is(CodeBlockSyntax.self) || (node.is(CodeBlockItemListSyntax.self) && node.parent?.is(AccessorBlockSyntax.self) == true) {
                return scope.isPublic && scope.isInlinable ? .visitChildren : .skipChildren
            }
            guard scope.isPublic else { return .visitChildren }
            if let attribute = node.as(AttributeSyntax.self) {
                // The arguments, as in `@available(iOS 17, *)`, name no declarations.
                if let name = attribute.attributeName.as(IdentifierTypeSyntax.self) {
                    names.types.insert(name.name.text)
                }
                return .skipChildren
            }
            if let type = node.as(IdentifierTypeSyntax.self) {
                names.types.insert(type.name.text)
            } else if let reference = node.as(DeclReferenceExprSyntax.self),
                      node.parent?.as(MemberAccessExprSyntax.self)?.declName.id != reference.id {
                names.values.insert(reference.baseName.text)
            }
            return .visitChildren
        }

        override func visitAnyPost(_ node: Syntax) {
            if node.asProtocol((any DeclSyntaxProtocol).self) != nil {
                scopes.removeLast()
            }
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
