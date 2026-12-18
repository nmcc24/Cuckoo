// A `~Copyable` generic type that an extension makes `Copyable` for copyable arguments is `~Copyable` where one of
// its arguments is: the mock records that parameter as a placeholder, and keeps a copyable instance's argument.
struct Ticket: ~Copyable {
    var id: Int
}

struct Holder<T: ~Copyable>: ~Copyable {
    var value: T
}

extension Holder: Copyable where T: Copyable {}

protocol Booth {
    func inspect(_ holder: borrowing Holder<Ticket>) -> Int
    func keep(_ holder: Holder<Int>)
    func maybe(_ holder: borrowing Holder<Holder<Ticket>>?)
}
