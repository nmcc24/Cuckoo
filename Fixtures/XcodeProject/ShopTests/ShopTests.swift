import Cuckoo
import Testing
@testable import Billing
@testable import Core
@testable import Shop

@MainActor
@Test(.cuckoo())
func checkoutShowsTheTotalAndCharges() async {
    let view = MockCartView()
    let payments = MockPaymentService()
    stub(view) { stub in
        when(stub.show(total: any())).thenDoNothing()
    }
    stub(payments) { stub in
        when(stub.charge(cents: 250)).thenReturn("receipt-1")
    }

    let receipt = await Checkout(view: view, payments: payments).pay(cents: 250)

    #expect(receipt == "receipt-1")
    verify(view).show(total: 250)
    verify(payments).charge(cents: 250)
}

@MainActor
@Test(.cuckoo())
func aDeclinedPaymentGivesNoReceipt() async {
    let view = MockCartView()
    let payments = MockPaymentService()
    stub(view) { stub in
        when(stub.show(total: any())).thenDoNothing()
    }
    stub(payments) { stub in
        when(stub.charge(cents: any())).thenThrow(PaymentError.declined)
    }

    #expect(await Checkout(view: view, payments: payments).pay(cents: 100) == nil)
}

// Shop and Core both declare `Receipt`: each module's mocks are in a file that imports only that module.
@Test(.cuckoo())
func mocksOfTwoModulesUseTheirOwnSameNamedType() {
    let printer = MockReceiptPrinter()
    let archive = MockReceiptArchive()
    stub(printer) { stub in
        when(stub.printReceipt(any())).thenDoNothing()
    }
    stub(archive) { stub in
        when(stub.latest()).thenReturn(Core.Receipt(number: 7))
    }

    printer.printReceipt(Shop.Receipt(code: "A1"))
    #expect(archive.latest() == Core.Receipt(number: 7))
    verify(printer).printReceipt(equal(to: Shop.Receipt(code: "A1")))
}

// The target "Billing Kit" builds the module Billing, which declares a `Receipt` as Core does: the plugin reads its
// files as Billing's, so Billing's mocks import its own `Receipt` by name.
@Test(.cuckoo())
func mocksOfARenamedTargetUseItsOwnSameNamedType() {
    let sender = MockInvoiceSender()
    stub(sender) { stub in
        when(stub.send(any())).thenReturn(true)
    }

    #expect(sender.send(Billing.Receipt(total: 3)))
    verify(sender).send(equal(to: Billing.Receipt(total: 3)))
}

// A mock in Shop's file inherits a member naming Core's `Receipt`, which the generator writes `Core::Receipt`.
@Test(.cuckoo())
func anInheritedMemberKeepsItsModulesType() {
    let book = MockReceiptBook()
    stub(book) { stub in
        when(stub.receipt(number: 3)).thenReturn(Core.Receipt(number: 3))
        when(stub.add(any())).thenDoNothing()
    }

    book.add(Shop.Receipt(code: "B2"))
    #expect(book.receipt(number: 3) == Core.Receipt(number: 3))
    verify(book).add(equal(to: Shop.Receipt(code: "B2")))
}
