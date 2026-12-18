public protocol StockLevels {
    func count(of sku: String) -> Int
}

public struct Restocker {
    let levels: any StockLevels

    public init(levels: any StockLevels) {
        self.levels = levels
    }

    public func needsRestock(_ sku: String) -> Bool {
        levels.count(of: sku) < 5
    }
}
