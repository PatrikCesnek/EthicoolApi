// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EthicoolApi",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "EthicoolRobot"),
        .executableTarget(name: "ethicool-robot", dependencies: ["EthicoolRobot"]),
        .testTarget(name: "EthicoolRobotTests", dependencies: ["EthicoolRobot"])
    ],
    swiftLanguageModes: [.v6]
)
