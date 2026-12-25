// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HausmeisterKit",
    platforms: [.iOS(.v17), .macOS(.v14), .watchOS(.v10)],
    products: [
        .library(name: "HACore", targets: ["HACore"]),
        .library(name: "HADashboard", targets: ["HADashboard"]),
        .library(name: "HARendering", targets: ["HARendering"]),
    ],
    targets: [
        // Authentication, networking (REST + WebSocket), entity models and the live entity store.
        .target(name: "HACore"),
        // Lovelace dashboard models, lenient parser, repository and live synchronisation.
        .target(name: "HADashboard", dependencies: ["HACore"]),
        // Native SwiftUI rendering: layout engine views, card registry, cards, actions.
        .target(name: "HARendering", dependencies: ["HACore", "HADashboard"]),
        .testTarget(name: "HACoreTests", dependencies: ["HACore"]),
        .testTarget(name: "HADashboardTests", dependencies: ["HADashboard", "HACore"]),
        .testTarget(name: "HARenderingTests", dependencies: ["HARendering", "HADashboard", "HACore"]),
    ],
    swiftLanguageModes: [.v6]
)
