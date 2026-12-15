// swift-tools-version:5.9
// Checks on-device transcription with the app's own WhisperEngine (copied in by CI) on a Taglish clip.
import PackageDescription

let package = Package(
    name: "WhisperCheck",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/argmaxinc/WhisperKit", from: "1.1.1")],
    targets: [
        .executableTarget(name: "WhisperCheck", dependencies: [.product(name: "WhisperKit", package: "WhisperKit")]),
    ]
)
