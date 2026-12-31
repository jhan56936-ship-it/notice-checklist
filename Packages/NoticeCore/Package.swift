// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NoticeCore",
    defaultLocalization: "ko",
    platforms: [.iOS(.v17), .macCatalyst(.v17), .macOS(.v14)],
    products: [.library(name: "NoticeCore", targets: ["NoticeCore"])],
    targets: [
        .target(name: "NoticeCore"),
        .testTarget(name: "NoticeCoreTests", dependencies: ["NoticeCore"]),
    ]
)
