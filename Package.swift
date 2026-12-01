// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CorvusHub",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "CorvusHub", targets: ["CorvusHub"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .executableTarget(name: "CorvusHub", dependencies: ["CSQLite"], resources: [.process("Resources")])
    ]
)
