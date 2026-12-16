import Foundation

/// Groq's hosted whisper-large-v3-turbo. Used when the iPhone is online and a key came from the notes computer;
/// much faster than the phone. If it fails, the piece is transcribed on the phone instead.
enum GroqEngine {
    private static let keyName = "groq-key"
    private static let url = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!

    static var key: String? {
        get { Keychain.get(keyName) }
        set { if let v = newValue, !v.isEmpty { Keychain.set(keyName, v) } else { Keychain.remove(keyName) } }
    }

    /// Settings > Transcription > Use Groq When Online.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "groq-on") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "groq-on") }
    }

    static var usable: Bool { enabled && key != nil }

    /// Asks the notes computer for the Groq key (it reads groq_key.txt). Quietly does nothing if it can't.
    static func refreshKey() async {
        guard let api = NotesAPI.current, let o = try? await api.json("GET", "transcribe", timeout: 10) else { return }
        let k = o["groq_key"] as? String
        if k != key { key = k; Log.add(k == nil ? "groq key removed" : "groq key received") }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 45
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    static func transcribe(wav: URL, language: String?) async throws -> [Segment] {
        guard let key else { throw NSError(domain: "groq", code: 1, userInfo: [NSLocalizedDescriptionKey: "No Groq key"]) }
        let audio = try Data(contentsOf: wav)
        let b = "chalk-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(b)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", "whisper-large-v3-turbo")
        field("response_format", "verbose_json")
        field("temperature", "0")
        if let language { field("language", language) }
        body.append(Data("--\(b)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"piece.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(b)--\r\n".utf8))

        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        r.setValue("multipart/form-data; boundary=\(b)", forHTTPHeaderField: "Content-Type")
        let (d, resp) = try await session.upload(for: r, from: body)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let msg = String(data: d.prefix(200), encoding: .utf8) ?? ""
            throw NSError(domain: "groq", code: code, userInfo: [NSLocalizedDescriptionKey: "Groq \(code): \(msg)"])
        }
        return try parse(d)
    }

    /// verbose_json -> segments, with the same filters as on-device transcription.
    static func parse(_ d: Data) throws -> [Segment] {
        struct R: Decodable {
            struct S: Decodable {
                var start: Double
                var end: Double
                var text: String
                var no_speech_prob: Double?
                var avg_logprob: Double?
            }
            var segments: [S]?
        }
        let r = try JSONDecoder().decode(R.self, from: d)
        var out: [Segment] = []
        for s in r.segments ?? [] {
            if (s.no_speech_prob ?? 0) > 0.7 && (s.avg_logprob ?? 0) < -0.8 { continue }
            let text = WhisperEngine.clean(s.text)
            if text.isEmpty || WhisperEngine.junk(text) { continue }
            if out.last?.text == text { continue }
            out.append(Segment(start: s.start, end: s.end, text: text))
        }
        return out
    }
}
