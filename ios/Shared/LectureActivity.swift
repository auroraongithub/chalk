import ActivityKit
import AppIntents
import Foundation

/// The Live Activity shown on the Lock Screen and Dynamic Island while recording.
struct LectureActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var started: Date
        var lastLine: String
        var marks: Int
        var paused: Bool
        /// Recent loudness, 0...1, oldest first.
        var bars: [Double] = []
    }

    var subject: String
}

/// Mark button on the Live Activity. Runs in the app's process.
struct MarkIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Mark"
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run { MarkCenter.shared.mark() }
        return .result()
    }
}

/// Bridge from the intent to the recording session (set by the app).
@MainActor
final class MarkCenter {
    static let shared = MarkCenter()
    var handler: (() -> Void)?
    func mark() { handler?() }
}
