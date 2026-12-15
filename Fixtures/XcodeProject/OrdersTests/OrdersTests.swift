import Cuckoo
import Testing
@testable import Orders

// Orders imports Billing, whose target is named "Billing Kit", and both declare `Invoice`. The entry lists no
// Billing file: the plugin knows Billing's files by its target's product name, so Orders' mocks import Orders'
// own `Invoice` by name.
@Test(.cuckoo())
func mocksOfAModuleImportingARenamedTargetUseTheirOwnType() {
    let book = MockOrderBook()
    stub(book) { stub in
        when(stub.invoice(for: 4)).thenReturn(Invoice(order: 4))
    }

    #expect(book.invoice(for: 4) == Invoice(order: 4))
    verify(book).invoice(for: 4)
}
