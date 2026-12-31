// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Lab", platforms: [.macOS("26.0")], dependencies: [.package(path: "../Packages/LelvoCore")],
                      targets: [.executableTarget(name: "Lab", dependencies: ["LelvoCore"])])
