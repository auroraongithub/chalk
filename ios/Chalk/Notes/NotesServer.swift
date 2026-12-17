import Foundation
import Security

/// Where notes are written: a computer the user linked by scanning its code. Kept modular so another
/// notes provider (a paid service, an API key) can stand behind the same calls later.
enum NotesLink {
    private static let urlsKey = "notes-urls"
    private static let goodKey = "notes-good-url"

    static var urls: [String] {
        get { UserDefaults.standard.stringArray(forKey: urlsKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: urlsKey) }
    }

    static var good: String? {
        get { UserDefaults.standard.string(forKey: goodKey) }
        set { UserDefaults.standard.set(newValue, forKey: goodKey) }
    }

    /// UI tests run an unsigned build, where the keychain isn't available; the token is passed at launch instead.
    nonisolated(unsafe) private static var testToken: String? = Demo.e2e ? Demo.arg("-token") : nil

    static var token: String? {
        get { testToken ?? Keychain.get("notes-token") }
        set {
            if Demo.e2e { testToken = newValue; return }
            if let v = newValue { Keychain.set("notes-token", v) } else { Keychain.remove("notes-token") }
        }
    }

    static var isLinked: Bool { Demo.isOn ? Demo.screen != "onboarding" : (!urls.isEmpty && token != nil) }

    static var host: String {
        if Demo.isOn { return "Sean's PC" }
        let u = good ?? urls.first ?? ""
        return URL(string: u)?.host() ?? u
    }

    static func unlink() {
        urls = []
        good = nil
        token = nil
    }

    /// A scanned or typed link: `chalk://link?u=http://a:8795,http://b:8795&c=ABCD2345`, or an address and code.
    struct Pending {
        var urls: [String]
        var code: String
    }

    static func parse(_ s: String) -> Pending? {
        guard let c = URLComponents(string: s.trimmingCharacters(in: .whitespacesAndNewlines)), c.scheme == "chalk" else { return nil }
        let items = c.queryItems ?? []
        let urls = (items.first { $0.name == "u" }?.value ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty }
        let code = items.first { $0.name == "c" }?.value ?? ""
        guard !urls.isEmpty, !code.isEmpty else { return nil }
        return Pending(urls: urls, code: code)
    }

    /// "192.168.1.5" -> "http://192.168.1.5:8795"
    static func normalize(_ address: String) -> String {
        var a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.contains("://") { a = "http://" + a }
        if var c = URLComponents(string: a) {
            if c.port == nil { c.port = 8795 }
            c.path = ""
            return c.string ?? a
        }
        return a
    }

    /// Claims the one-time code and keeps the token.
    static func link(_ p: Pending) async throws {
        let api = NotesAPI(urls: p.urls, token: nil)
        // the first try sets off iOS's Local Network question and fails while it's on screen; keep trying for a bit
        var found: String?
        for attempt in 0..<5 {
            if let b = try? await api.reachable() { found = b; break }
            if attempt < 4 { try? await Task.sleep(for: .seconds(3)) }
        }
        guard let base = found else { throw NotesError.cantLink }
        let r: [String: String] = try await api.call("POST", "pair", body: ["code": p.code], base: base)
        guard let tok = r["token"] else { throw NotesError.message("That code didn't work. Make a new one and try again.") }
        urls = p.urls
        good = base
        token = tok
    }
}

enum NotesError: LocalizedError {
    case message(String)
    case notLinked
    case unreachable
    case cantLink

    var errorDescription: String? {
        switch self {
        case .message(let m): m
        case .notLinked: "Notes aren't set up."
        case .unreachable: "Can't reach your computer. Check that it's on and connected."
        case .cantLink: "Can't reach your notes computer. Check that Chalk is on in Settings > Privacy & Security > Local Network, and that this iPhone is on the same Wi-Fi (or on Tailscale)."
        }
    }
}

/// The notes server's HTTP API.
struct NotesAPI {
    var urls: [String]
    var token: String?

    static var current: NotesAPI? {
        guard let t = NotesLink.token, !NotesLink.urls.isEmpty else { return nil }
        var u = NotesLink.urls
        if let g = NotesLink.good, let i = u.firstIndex(of: g) { u.remove(at: i); u.insert(g, at: 0) }
        return NotesAPI(urls: u, token: t)
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    /// The first address that answers.
    func reachable() async throws -> String {
        for u in urls {
            guard let url = URL(string: u + "/api/ping") else { continue }
            var r = URLRequest(url: url)
            r.timeoutInterval = 4
            if let (d, resp) = try? await Self.session.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
               let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["app"] as? String == "chalk" {
                if NotesLink.urls.contains(u) { NotesLink.good = u }
                return u
            }
        }
        throw NotesError.unreachable
    }

    func raw(_ method: String, _ path: String, body: Data? = nil, contentType: String = "application/json",
             base: String? = nil, timeout: TimeInterval = 20, cellular: Bool = true) async throws -> Data {
        let b: String
        if let base { b = base } else { b = try await reachable() }
        guard let url = URL(string: b + "/api/" + path) else { throw NotesError.unreachable }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = timeout
        r.allowsExpensiveNetworkAccess = cellular
        if let token { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            r.httpBody = body
            r.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let (d, resp) = try await Self.session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw NotesError.message("This iPhone isn't linked anymore. Link it again in Settings.") }
        guard (200..<300).contains(code) else {
            let msg = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["error"] as? String
            throw NotesError.message(msg.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Something went wrong (\(code)).")
        }
        return d
    }

    func call<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil, base: String? = nil,
                            timeout: TimeInterval = 20) async throws -> T {
        let data = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        let d = try await raw(method, path, body: data, base: base, timeout: timeout)
        return try JSONDecoder().decode(T.self, from: d)
    }

    func json(_ method: String, _ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 20) async throws -> [String: Any] {
        let data = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        let d = try await raw(method, path, body: data, timeout: timeout)
        return (try JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }
}

enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "chalk", kSecAttrAccount as String: key]
    }

    static func get(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ key: String, _ value: String) {
        remove(key)
        var q = query(key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let st = SecItemAdd(q as CFDictionary, nil)
        if st != errSecSuccess { Log.add("keychain save failed: \(st)") }
    }

    static func remove(_ key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}
