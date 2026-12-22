// A typealias of Core's type, which a public mock naming it can use only through a public import of Core.
public import CuckooSplitCore

public typealias Price = Money

public protocol Payment {
    func pay(_ price: Price) -> Bool
    // Its mock throws `any Swift.Error`, which needs no import.
    func cancel() throws
}
