import Cuckoo
import InventoryCore
import Testing

@Test(.cuckoo())
func restocksBelowFive() {
    let levels = MockStockLevels()
    stub(levels) { stub in
        when(stub.count(of: "apple")).thenReturn(2)
    }

    #expect(Restocker(levels: levels).needsRestock("apple"))
    verify(levels).count(of: "apple")
}
