import AppIntents
import Foundation

/// "Record Class": opens Chalk on the new-recording sheet, or on the live screen when already recording.
/// Used by the Action button, Control Center, the Lock Screen, Siri and Shortcuts.
struct RecordClassIntent: AppIntent {
    static var title: LocalizedStringResource = "Record Class"
    static var description = IntentDescription("Opens Chalk ready to record.")
    static var openAppWhenRun: Bool = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        StartRequest.shared.request()
        return .result()
    }
}

/// Bridge from the intent to the home screen (set by the app).
@MainActor
final class StartRequest {
    static let shared = StartRequest()
    var handler: (() -> Void)?
    var pending = false

    func request() {
        if let handler { handler() } else { pending = true }
    }
}
