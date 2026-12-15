// Billing declares a public `Invoice` too: in this file, `Invoice` is Orders' own.
import Billing

protocol OrderBook {
    func invoice(for order: Int) -> Invoice
}
