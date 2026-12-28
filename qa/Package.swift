// swift-tools-version: 5.9
// QA only: the app itself is built by build.sh. Every App/*.swift but main.swift (symlinks) as a library, for the scenario tests.
// Needs build/ filled by one ./build.sh (Sparkle, PadinaDesignSystem). Run through Scripts/qa.sh.
import PackageDescription

let root = String(#filePath.dropLast("/qa/Package.swift".count))
let sparkle = root + "/build/sparkle-2.10.1"

let package = Package(
    name: "OVGWQA",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../build/PadinaDesignSystem-b07390a")],
    targets: [
        .target(name: "OVGWCore", dependencies: [.product(name: "PadinaDesignSystem", package: "PadinaDesignSystem-b07390a")],
                swiftSettings: [.unsafeFlags(["-F", sparkle])],
                linkerSettings: [.unsafeFlags(["-F", sparkle, "-Xlinker", "-rpath", "-Xlinker", sparkle]), .linkedFramework("Sparkle")]),
        .testTarget(name: "OVGWQATests", dependencies: ["OVGWCore", .product(name: "PadinaDesignSystem", package: "PadinaDesignSystem-b07390a")], swiftSettings: [.unsafeFlags(["-F", sparkle])]),
    ]
)
