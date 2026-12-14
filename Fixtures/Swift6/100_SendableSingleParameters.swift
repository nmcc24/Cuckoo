import Cuckoo

// A `Sendable` mock's stubbing proxy matches its only parameter with the matchable's own matcher, not a key path
// into the argument: `\.self` can't be rooted at `AnyObject`, and in the Swift 5 mode with complete concurrency
// checking, a key path literal is only `Sendable` with the `InferSendableFromCaptures` feature. A parameter beside others keeps its `\.0` key path, which
// may be rooted at a tuple holding `AnyObject`.
typealias ObserverOwner = AnyObject

protocol Observing: Sendable {
    func stopObserving(owner: ObserverOwner)
    func stop(owner: AnyObject?)
    func observe(owner: ObserverOwner, handler: @escaping @Sendable () -> Void)
    func name(_ value: String) -> String
    func fail(_ error: any Error)
    subscript(owner: AnyObject) -> Int { get set }
}

func useObserving(_ mock: MockObserving) {
    let owner = NSObjectLike()
    stub(mock) { stub in
        when(stub.stopObserving(owner: any())).thenDoNothing()
        when(stub.stop(owner: isNil())).thenDoNothing()
        when(stub.observe(owner: any(), handler: any())).thenDoNothing()
        when(stub.name(equal(to: "a"))).thenReturn("b")
        when(stub[any()].get).thenReturn(1)
    }
    mock.stopObserving(owner: owner)
}

final class NSObjectLike: Sendable {}
