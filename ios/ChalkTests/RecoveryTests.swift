import AVFoundation
import SwiftData
import XCTest
@testable import Chalk

/// The app closed mid-class: the class is repaired on the next launch.
@MainActor
final class RecoveryTests: XCTestCase {
    func testClassLeftRecordingIsRecovered() throws {
        let container = try ModelContainer(for: SchoolYear.self, Subject.self, Term.self, Lecture.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let l = Lecture(id: "recover-test", term: nil)
        l.stateRaw = LectureState.recording.rawValue
        container.mainContext.insert(l)
        let f = LectureFiles(id: l.id)
        defer { f.delete() }
        // two pieces on disk, the first already transcribed; no full recording (it's only closed at End)
        let tone = (0..<Int(Recorder.rate) * 2).map { Float(sin(Double($0) * 0.05) * 0.3) }
        try Wav.write(tone, to: f.pieceURL(0))
        try Wav.write(tone, to: f.pieceURL(1))
        f.savePieces([Piece(n: 0, t0: 0, dur: 2, lines: [], done: true),
                      Piece(n: 1, t0: 2, dur: 2, lines: [], done: false)])
        try? FileManager.default.removeItem(at: f.audio)

        Recovery.recover(l)

        XCTAssertEqual(l.state, .transcribing, "the untranscribed piece still has to be done")
        XCTAssertEqual(l.pieces, 2)
        XCTAssertEqual(l.duration, 4, accuracy: 0.01)
        let audio = try AVAudioFile(forReading: f.audio)
        XCTAssertEqual(Double(audio.length) / audio.fileFormat.sampleRate, 4, accuracy: 0.2, "audio rebuilt from the pieces")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.pieceURL(0).path), "transcribed piece's audio can go")
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.pieceURL(1).path), "piece still to transcribe stays")
    }
}
