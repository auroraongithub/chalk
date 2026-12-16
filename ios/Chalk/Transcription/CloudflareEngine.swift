import Foundation

/// Cloudflare Workers AI's whisper-large-v3-turbo: the same model as Groq, used when Groq's free limit is reached.
/// Its free allowance is daily (about 3.5 hours of audio), reset at 00:00 UTC. The token comes from the notes computer.
enum CloudflareEngine {
    private static let tokenName = "cf-token"

    static var token: String? {
        get { Keychain.get(tokenName) }
        set { if let v = newValue, !v.isEmpty { Keychain.set(tokenName, v) } else { Keychain.remove(tokenName) } }
    }

    static var account: String? {
        get { UserDefaults.standard.string(forKey: "cf-account") }
        set { UserDefaults.standard.set(newValue, forKey: "cf-account") }
    }

    /// Shares the "Transcribe Online" switch with Groq.
    static var usable: Bool { GroqEngine.enabled && token != nil && account != nil && !limited }

    static var waitUntil: Date? {
        get { UserDefaults.standard.object(forKey: "cf-wait") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "cf-wait") }
    }
    static var limited: Bool { (waitUntil ?? .distantPast) > .now }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        return URLSession(configuration: c)
    }()

    static func transcribe(wav: URL, language: String?) async throws -> [Segment] {
        guard let token, let account,
              let url = URL(string: "https://api.cloudflare.com/client/v4/accounts/\(account)/ai/run/@cf/openai/whisper-large-v3-turbo")
        else { throw NSError(domain: "cloudflare", code: 1, userInfo: [NSLocalizedDescriptionKey: "No Cloudflare token"]) }
        var body: [String: Any] = ["audio": try Data(contentsOf: wav).base64EncodedString()]
        if let language { body["language"] = language }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let msg = String(data: d.prefix(300), encoding: .utf8) ?? ""
            if code == 429 && !(msg.contains("3036") || msg.lowercased().contains("neurons")) {
                // too many at once: back off for a moment
                waitUntil = Date().addingTimeInterval(5)
            } else if msg.contains("3036") || msg.lowercased().contains("neurons") {
                // the free daily allowance is used up: it comes back at midnight UTC
                var utc = Calendar(identifier: .gregorian)
                utc.timeZone = TimeZone(identifier: "UTC")!
                waitUntil = utc.nextDate(after: .now, matching: DateComponents(hour: 0, minute: 1), matchingPolicy: .nextTime)
                Log.add("cloudflare allowance used up")
            }
            throw NSError(domain: "cloudflare", code: code, userInfo: [NSLocalizedDescriptionKey: "Cloudflare \(code): \(msg)"])
        }
        // {"result": {"segments": [...]}, "success": true}: same segment fields as Groq's verbose_json
        guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any], let result = o["result"] else {
            throw NSError(domain: "cloudflare", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cloudflare: no result"])
        }
        return try GroqEngine.parse(JSONSerialization.data(withJSONObject: result))
    }
}
