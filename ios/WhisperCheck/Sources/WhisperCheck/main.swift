import Foundation
import WhisperKit

// usage: WhisperCheck <model> <clip.wav> <models dir>
let args = CommandLine.arguments
let model = args.count > 1 ? args[1] : "openai_whisper-large-v3-v20240930_turbo"
let clip = args.count > 2 ? args[2] : "clip.wav"
let base = URL(fileURLWithPath: args.count > 3 ? args[3] : "models")

let t0 = Date()
let folder = try await WhisperKit.download(variant: model, downloadBase: base)
print("downloaded \(model) in \(Int(Date().timeIntervalSince(t0))) s")

let t1 = Date()
try await WhisperEngine.shared.load(model: model, folder: folder)
print("loaded in \(Int(Date().timeIntervalSince(t1))) s")

let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: clip)
let seconds = Double(samples.count) / 16000
let prompt = "IT 212 Database Systems. normalization, 1NF, 2NF, ER diagrams. Lecture in Taglish (Filipino and English mixed). Sige, so ang next topic natin is"
let t2 = Date()
let segs = try await WhisperEngine.shared.transcribe(samples, prompt: prompt, language: nil)
let took = Date().timeIntervalSince(t2)
for s in segs { print(String(format: "%6.1f  %@", s.start, s.text)) }
print(String(format: "%.1f s of audio in %.1f s (%.1fx real time)", seconds, took, seconds / took))

let text = segs.map(\.text).joined(separator: " ").lowercased()
let words = ["database", "redundancy", "normal", "value", "cell", "bawat", "yung", "diba", "quiz", "ang"]
let hits = words.filter { text.contains($0) }
print("found \(hits.count)/\(words.count): \(hits.joined(separator: ", "))")
if hits.count < 6 {
    print("FAIL: transcript is missing too many expected words")
    exit(1)
}
print("PASS")
