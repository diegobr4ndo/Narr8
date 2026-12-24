// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Narr8",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Narr8", targets: ["Narr8"])],
    targets: [
        .executableTarget(name: "Narr8", resources: [.embedInCode("Logos")]),
        .testTarget(name: "Narr8Tests", dependencies: ["Narr8"])
    ]
)
