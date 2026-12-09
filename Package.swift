// swift-tools-version: 6.2
// Only for `make test`: the app itself is built by scripts/build.sh. FlockCore is the app's pure logic and its
// sampler (Sources/Core), compiled into the app directly and tested here on its own.
import PackageDescription

let package = Package(
    name: "Flock",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "FlockCore", path: "Sources/Core"),
        .testTarget(name: "FlockTests", dependencies: ["FlockCore"], path: "Tests/FlockTests"),
    ]
)
