// Shop declares a `Receipt` too; see Shop/Receipt.swift. Public for Shop's `ReceiptBook`, which refines a Core
// protocol naming it.
public struct Receipt: Equatable {
    public let number: Int
}
