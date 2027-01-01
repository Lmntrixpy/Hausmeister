// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HausmeisterKit",
    platforms: [.iOS(.v17), .macOS(.v15), .watchOS(.v10)],
    products: [
        .library(name: "HACore", targets: ["HACore"]),
        .library(name: "HADashboard", targets: ["HADashboard"]),
        .library(name: "HARendering", targets: ["HARendering"]),
        .library(name: "HATerminal", targets: ["HATerminal"]),
    ],
    dependencies: [
        // SSH client (password and public-key authentication, PTY sessions). 0.11.x uses the
        // author's own swift-nio-ssh fork; later versions moved to a third-party fork.
        .package(url: "https://github.com/orlandos-nl/Citadel.git", exact: "0.11.1"),
        // Already required by Citadel; listed to use their types directly.
        .package(url: "https://github.com/Joannis/swift-nio-ssh.git", "0.3.4" ..< "0.4.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.12.3"),
        // VT100/xterm terminal emulator with a UIKit view. 1.10.x has no build-tool plugins.
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.10.1"),
        // Google's WebRTC as a binary framework, for live cameras. Releases follow Chromium.
        .package(url: "https://github.com/stasel/WebRTC.git", exact: "159.0.0"),
    ],
    targets: [
        // Authentication, networking (REST + WebSocket), entity models and the live entity store.
        .target(name: "HACore"),
        // Lovelace dashboard models, lenient parser, repository and live synchronisation.
        .target(name: "HADashboard", dependencies: ["HACore"]),
        // Native SwiftUI rendering: layout engine views, card registry, cards, actions.
        .target(name: "HARendering", dependencies: ["HACore", "HADashboard", .product(name: "WebRTC", package: "WebRTC")]),
        // OpenSSH's bcrypt_pbkdf for passphrase-protected keys (Citadel only accepts < 18 rounds).
        .target(name: "CBcryptPBKDF"),
        // SSH shell: connection profile, keys, known hosts, themes and the terminal view (iOS).
        .target(name: "HATerminal", dependencies: [
            "HACore",
            "CBcryptPBKDF",
            .product(name: "Citadel", package: "Citadel"),
            .product(name: "NIOSSH", package: "swift-nio-ssh"),
            .product(name: "NIOCore", package: "swift-nio"),
            .product(name: "Crypto", package: "swift-crypto"),
            .product(name: "_CryptoExtras", package: "swift-crypto"),
            .product(name: "SwiftTerm", package: "SwiftTerm"),
        ]),
        .testTarget(name: "HACoreTests", dependencies: ["HACore"]),
        .testTarget(name: "HADashboardTests", dependencies: ["HADashboard", "HACore"]),
        .testTarget(name: "HARenderingTests", dependencies: [
            "HARendering", "HADashboard", "HACore",
            .product(name: "WebRTC", package: "WebRTC"),
        ]),
        .testTarget(name: "HATerminalTests", dependencies: [
            "HATerminal",
            .product(name: "NIOSSH", package: "swift-nio-ssh"),
        ]),
    ],
    swiftLanguageModes: [.v6]
)
