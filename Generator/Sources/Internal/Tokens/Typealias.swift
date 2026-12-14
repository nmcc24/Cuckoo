import SwiftSyntax
import SwiftParser

struct Typealias: Token, CustomStringConvertible {
    var parent: Reference<any Token>?

    let alias: String
    let original: String
    /// Whether it's declared `public`: a public mock that names it needs a public import of its original's module.
    var isPublic = false

    var description: String {
        "typealias \(alias) = \(original)"
    }
}

extension Typealias {
    init(syntax: TypeAliasDeclSyntax) {
        self.init(
            alias: [
                syntax.name.filteredDescription,
                syntax.genericParameterClause?.trimmedDescription
            ]
            .compactMap { $0 }
            .joined(),
            original: syntax.initializer.value.trimmedDescription,
            isPublic: syntax.modifiers.contains { $0.name.tokenKind == .keyword(.public) }
        )
    }
}
