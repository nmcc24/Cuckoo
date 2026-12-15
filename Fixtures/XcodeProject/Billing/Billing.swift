// The target "Billing Kit" builds the module Billing, its PRODUCT_NAME. Core declares a `Receipt` too: in this
// file, `Receipt` is Billing's own.
import Core

protocol InvoiceSender {
    func send(_ receipt: Receipt) -> Bool
}
