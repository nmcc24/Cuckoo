protocol Clock {
    func now() -> Int
}

struct Stopwatch {
    let clock: any Clock

    func elapsed(since start: Int) -> Int {
        clock.now() - start
    }
}

protocol ReceiptArchive {
    func latest() -> Receipt
}

/// Shop's `ReceiptBook` refines it: its mock, in Shop's mocks file, has to name Core's `Receipt`.
public protocol ReceiptSource {
    func receipt(number: Int) -> Receipt
}
