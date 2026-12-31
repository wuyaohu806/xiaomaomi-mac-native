// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "XiaomaomiNative",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "XiaomaomiNative", path: "Sources/XiaomaomiNative")
    ]
)
