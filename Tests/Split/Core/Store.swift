// The concrete store needs Foundation publicly, its protocol doesn't: the mocks import Foundation plainly.
public import Foundation

public struct Item: Equatable, Sendable {
    public let name: String
    public init(name: String) { self.name = name }
}

public struct Money: Equatable, Sendable {
    public let cents: Int
    public init(cents: Int) { self.cents = cents }
}

public protocol ItemStore {
    func item(at index: Int) -> Item
}

public struct DefaultItemStore: ItemStore {
    public let created: Date
    public init(created: Date) { self.created = created }
    public func item(at index: Int) -> Item { Item(name: "\(index)") }
}

/// An open class of a module the mocks import without `@testable`: its mock overrides only the `open` members, as a
/// subclass outside the module can.
open class Till {
    public init() {}
    open func total() -> Money { Money(cents: 0) }
    public func owner() -> String { "real" }
    func audit() -> Bool { true }
}

/// An SPI type, which each module's mocks import by name with its group: the module's import has only the groups the
/// mocked declarations use.
@_spi(Ledger) public struct Stamp: Sendable {
    public init() {}
}
