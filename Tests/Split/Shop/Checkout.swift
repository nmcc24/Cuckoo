// The concrete checkout needs Core and Dispatch publicly, its protocol doesn't: the mocks import Core plainly, even
// where they name `ItemList`, as Swift requires a public import for a typealias of a named type only. The protocol
// names Foundation's `Date`, which the mocks import publicly, and which doesn't keep Dispatch public.
public import CuckooSplitCore
public import Dispatch
public import Foundation

public struct Receipt: Equatable, Sendable {
    public let total: Int
    public init(total: Int) { self.total = total }
}

public typealias ItemList = [Item]

public protocol Checkout {
    func receipt(at date: Date) -> Receipt
    func add(_ items: ItemList)
}

public struct DefaultCheckout: Checkout {
    public let store: any ItemStore
    public let queue: DispatchQueue
    public init(store: any ItemStore, queue: DispatchQueue) {
        self.store = store
        self.queue = queue
    }
    public func receipt(at date: Date) -> Receipt { Receipt(total: 0) }
    public func add(_ items: ItemList) {}
}
