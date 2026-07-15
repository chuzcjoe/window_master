// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "WindowMaster",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "WindowMaster", targets: ["WindowMaster"])
    ],
    targets: [
        .executableTarget(
            name: "WindowMaster",
            path: "Sources/WindowMaster"
        )
    ]
)
