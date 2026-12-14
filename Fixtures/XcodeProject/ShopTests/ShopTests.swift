import Cuckoo
import Testing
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
