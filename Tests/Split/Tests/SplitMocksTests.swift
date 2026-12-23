import Cuckoo
@testable import CuckooSplitMocks
@testable import CuckooSplitCore
@testable import CuckooSplitPay
@testable import CuckooSplitShop
import Foundation
import Testing

/// The mocks of an entry whose sources span modules, one file per module, which `CuckooSplitMocks` builds with no
/// warning: a public import that no public declaration uses would be one, and it treats warnings as errors.
@Suite
struct SplitMocksTests {
    @Test
    func eachModulesMocksWork() {
        let store = MockItemStore()
        stub(store) { when($0.item(at: 1)).thenReturn(Item(name: "one")) }
        #expect(store.item(at: 1) == Item(name: "one"))

        let checkout = MockCheckout()
        let date = Date(timeIntervalSince1970: 0)
        stub(checkout) { when($0.receipt(at: equal(to: date))).thenReturn(Receipt(total: 3)) }
        #expect(checkout.receipt(at: date).total == 3)

        stub(checkout) { when($0.add(any())).thenDoNothing() }
        checkout.add([Item(name: "one")])
        verify(checkout).add(any())

        let payment = MockPayment()
        stub(payment) { when($0.pay(equal(to: Money(cents: 5)))).thenReturn(true) }
        #expect(payment.pay(Money(cents: 5)))

        let refunding = MockRefunding()
        stub(refunding) { when($0.refund(any())).thenDoNothing() }
        refunding.refund(Item(name: "one"))
        verify(refunding).refund(equal(to: Item(name: "one")))
    }

    /// Core is imported without `@testable`, so the mock of its open class overrides only the `open` members, and the
    /// others run the real implementation.
    @Test
    func aModuleImportedWithoutTestableKeepsItsOpenMembers() {
        let till = MockTill()
        stub(till) { when($0.total()).thenReturn(Money(cents: 7)) }
        #expect(till.total() == Money(cents: 7))
        #expect(till.owner() == "real")
        verify(till).total()
    }
}
