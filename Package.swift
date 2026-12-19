// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Juice",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Juice", targets: ["Juice"])],
    targets: [
        .executableTarget(name: "Juice", path: "Sources/Juice")
    ],
    swiftLanguageModes: [.v5]
)
