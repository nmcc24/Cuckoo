// Orders declares an `Invoice` too, and imports this module, which makes this one public.
public struct Invoice: Equatable {
    public let amount: Int

    public init(amount: Int) {
        self.amount = amount
    }
}
