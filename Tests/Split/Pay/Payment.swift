// A typealias of Core's type, which the mock names, and Core's module import, plain in the mocks.
public import CuckooSplitCore

public typealias Price = Money

public protocol Payment {
    func pay(_ price: Price) -> Bool
    // Its mock throws `any Swift.Error`, which needs no import.
    func cancel() throws
}
