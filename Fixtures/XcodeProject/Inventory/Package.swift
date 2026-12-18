// swift-tools-version: 6.0
// A local package whose product the Xcode project's InventoryTests mocks: Xcode doesn't tell the plugin about a test
// target's package products, so its Cuckoofile entry lists the product's files under their module.
import PackageDescription

let package = Package(
    name: "Inventory",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "InventoryKit", targets: ["InventoryCore"]),
    ],
    targets: [
        .target(name: "InventoryCore"),
    ]
)
