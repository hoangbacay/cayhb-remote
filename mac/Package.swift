// swift-tools-version:5.9
import PackageDescription

// The core has no window and no permission to need, so it is tested on any system.
var targets: [Target] = [
    .target(name: "CayhbCore"),
    .testTarget(name: "CayhbCoreTests", dependencies: ["CayhbCore"]),
]

#if os(macOS)
targets += [
    .target(name: "CayhbMac", dependencies: ["CayhbCore"]),
    .testTarget(name: "CayhbMacTests", dependencies: ["CayhbCore", "CayhbMac"]),
    .executableTarget(name: "cayhb-remote", dependencies: ["CayhbCore", "CayhbMac"]),
]
#endif

let package = Package(name: "cayhb-remote", platforms: [.macOS(.v13)], targets: targets)
