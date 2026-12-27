import Cocoa
import SwiftUI
import Speech
import AVFoundation
import Network
import CryptoKit
import Security

// MARK: - Voice assistant
//
// "Включи альбом …", "поставь плейлист …", "включи Metallica", "пауза", "дальше".
// Speech is recognised by macOS (on the Mac when the language supports it). Only the search goes
// to the Spotify Web API, with the user's own Client ID; playback is done by the Spotify app.
// The microphone is on only between a press of the mic button and the end of the phrase, and once more
// for the answer when the assistant asks which song was meant.

// MARK: Keychain

/// Without a paid developer certificate macOS ties an item to the exact build that made it: any other build has to
/// ask for the login password, after every update again, and may not even replace the item. So every build keeps
/// items of its own, and before an update the old build gives its secrets to the new one through a pipe.
/// Nothing is written to disk or shown in the process list.
enum Keychain {
    private static let legacy = "sabina.spotify"             // up to 2.1
    private static let accounts = ["refresh", "anthropic"]
    private static let mark = "keyService"                   // whose items are the current ones

    /// "aitore.keys." and the hash of this very build
    private static let own: String = {
        var code: SecCode?, still: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let c = code, SecCodeCopyStaticCode(c, [], &still) == errSecSuccess, let s = still,
              SecCodeCopySigningInformation(s, [], &info) == errSecSuccess,
              let hash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return "aitore.keys" }
        return "aitore.keys." + hash.prefix(8).map { String(format: "%02x", $0) }.joined()
    }()
    private static var moved = false

    static func get(_ account: String) -> String? {
        move()
        return read(own, account).value
    }

    static func set(_ account: String, _ value: String?) {
        move()
        write(own, account, value)
        UserDefaults.standard.set(own, forKey: mark)
    }

    /// Takes over what an older build has left behind. macOS asks here if that build could not hand it over;
    /// after a refusal the items stay where they are until the next launch
    private static func move() {
        guard !moved else { return }
        moved = true
        let old = UserDefaults.standard.string(forKey: mark) ?? legacy
        guard old != own else { return }
        for a in accounts {
            let (value, status) = read(old, a)
            if let v = value { write(own, a, v) } else if status != errSecItemNotFound { return }
        }
        UserDefaults.standard.set(own, forKey: mark)
        // Not worth a question if macOS refuses: nobody reads them any more
        SecKeychainSetUserInteractionAllowed(false)
        for a in accounts { write(old, a, nil) }
        SecKeychainSetUserInteractionAllowed(true)
    }

    private static func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func read(_ service: String, _ account: String) -> (value: String?, status: OSStatus) {
        var q = query(service, account), out: AnyObject?
        q[kSecReturnData as String] = true
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        return ((out as? Data).flatMap { String(data: $0, encoding: .utf8) }, status)
    }

    private static func write(_ service: String, _ account: String, _ value: String?) {
        var q = query(service, account)
        guard let d = value?.data(using: .utf8) else { SecItemDelete(q as CFDictionary); return }
        if SecItemUpdate(q as CFDictionary, [kSecValueData as String: d] as CFDictionary) == errSecSuccess { return }
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    // MARK: Between two builds

    /// `app` must have passed the signature check. Never asks anything; if it fails, all stays as it was
    @discardableResult static func handOver(to app: URL) -> Bool {
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        guard UserDefaults.standard.string(forKey: mark) == own, let name = Bundle(url: app)?.executableURL else { return false }
        var secrets: [String: String] = [:]
        for a in accounts { secrets[a] = read(own, a).value }
        guard !secrets.isEmpty, let data = try? JSONEncoder().encode(secrets) else { return false }
        let p = Process(), pipe = Pipe(), done = DispatchSemaphore(value: 0)
        p.executableURL = name
        p.arguments = ["--take-keys"]
        p.standardInput = pipe
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return false }
        // One short line fits into the pipe even if nobody reads it; writing to a program that has left must not end this one
        signal(SIGPIPE, SIG_IGN)
        try? pipe.fileHandleForWriting.write(contentsOf: data)
        try? pipe.fileHandleForWriting.close()
        guard done.wait(timeout: .now() + 10) == .success else { p.terminate(); return false }
        guard p.terminationStatus == 0 else { return false }
        for a in accounts { write(own, a, nil) }
        return true
    }

    /// Started by the previous build or by a script that installs a build: does its work and leaves
    static func serve(_ arguments: [String]) {
        switch arguments.dropFirst().first {
        case "--take-keys":
            SecKeychainSetUserInteractionAllowed(false)
            guard let s = try? JSONDecoder().decode([String: String].self, from: FileHandle.standardInput.readDataToEndOfFile()) else { exit(1) }
            for a in accounts {
                write(own, a, s[a])
                if read(own, a).value != s[a] { exit(1) }
            }
            UserDefaults.standard.set(own, forKey: mark)
            UserDefaults.standard.synchronize()
            exit(0)
        case "--give-keys":
            guard arguments.count == 3 else { exit(1) }
            let app = URL(fileURLWithPath: arguments[2])
            exit(Updater.signatureMatchesRunningApp(app) && handOver(to: app) ? 0 : 1)
        default: return
        }
    }
}

// MARK: Spotify Web API (PKCE, no client secret)

final class SpotifyAPI {
    static let shared = SpotifyAPI()
    static let port: UInt16 = 43821
    static var redirectURI: String { "http://127.0.0.1:\(port)/callback" }

    var clientID: String {
        get { UserDefaults.standard.string(forKey: "spotifyClientID") ?? "" }
        set {
            let v = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if v != clientID { logout() }
            UserDefaults.standard.set(v, forKey: "spotifyClientID")
            onChange?()
        }
    }
    /// The refresh token, read from the Keychain once per launch: every read of an item made by another
    /// build can make macOS ask for the login password
    private var refreshLoaded = false
    private var refreshCache: String?
    private var refreshToken: String? {
        get {
            if !refreshLoaded { refreshCache = Keychain.get("refresh"); refreshLoaded = true }
            return refreshCache
        }
        set {
            guard newValue != refreshToken else { return }     // Spotify often returns the same token
            refreshCache = newValue; refreshLoaded = true
            Keychain.set("refresh", newValue)
        }
    }
    var isLoggedIn: Bool { refreshToken != nil }
    var onChange: (() -> Void)?
    private(set) var lastError: String?

    private var accessToken: String?
    private var accessExpiry = Date.distantPast
    private var verifier = ""
    private var state = ""
    private var listener: NWListener?

    func logout() {
        Self.queueAllowed = false
        refreshToken = nil
        accessToken = nil
        onChange?()
    }

    // Login: browser → Spotify → http://127.0.0.1:43821/callback?code=… → token exchange
    func login() {
        guard !clientID.isEmpty else { lastError = tr("сначала вставьте Client ID"); onChange?(); return }
        verifier = Self.random(64)
        state = Self.random(16)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: "playlist-read-private playlist-read-collaborative user-read-playback-state user-read-currently-playing"),
        ]
        guard startListener() else { lastError = tr("порт %@ занят", "\(Self.port)"); onChange?(); return }
        NSWorkspace.shared.open(c.url!)
    }

    private func startListener() -> Bool {
        listener?.cancel()
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params) else { return false }
        l.newConnectionHandler = { [weak self] conn in
            conn.start(queue: .main)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
                let req = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let ok = self?.handleCallback(req) ?? false
                let body = ok ? tr("Aitore: вход в Spotify выполнен. Окно можно закрыть.")
                              : tr("Aitore: не удалось войти в Spotify. Попробуйте ещё раз из настроек.")
                let html = "<html><meta charset=utf-8><body style='font:16px -apple-system;padding:40px'>\(body)</body></html>"
                let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
                conn.send(content: resp.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
            }
        }
        l.start(queue: .main)
        listener = l
        // Give up waiting after 5 minutes
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self, weak l] in
            if let l = l, self?.listener === l { l.cancel(); self?.listener = nil }
        }
        return true
    }

    /// Returns true when the request was the callback with a code for our login
    private func handleCallback(_ request: String) -> Bool {
        guard let line = request.components(separatedBy: "\r\n").first,
              line.hasPrefix("GET /callback"),
              let path = line.split(separator: " ").dropFirst().first,
              let c = URLComponents(string: "http://127.0.0.1" + path) else { return false }
        let items = c.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value else {
            lastError = items.first(where: { $0.name == "error" })?.value ?? tr("вход отменён")
            onChange?()
            return false
        }
        listener?.cancel(); listener = nil
        token(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirectURI,
               "client_id": clientID, "code_verifier": verifier]) { _ in }
        return true
    }

    private func token(_ form: [String: String], done: @escaping (String?) -> Void) {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var c = URLComponents()
        c.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard let access = json?["access_token"] as? String else {
                    self.lastError = (json?["error_description"] as? String) ?? (json?["error"] as? String) ?? tr("нет связи со Spotify")
                    if (json?["error"] as? String) == "invalid_grant" { self.refreshToken = nil }
                    self.onChange?()
                    done(nil); return
                }
                self.accessToken = access
                self.accessExpiry = Date().addingTimeInterval(Double(json?["expires_in"] as? Int ?? 3600) - 60)
                if let s = json?["scope"] as? String { Self.queueAllowed = s.contains("user-read-playback-state") }
                if let r = json?["refresh_token"] as? String { self.refreshToken = r }
                self.lastError = nil
                self.onChange?()
                done(access)
            }
        }.resume()
    }

    private func withToken(_ done: @escaping (String?) -> Void) {
        if let t = accessToken, Date() < accessExpiry { done(t); return }
        guard let refresh = refreshToken, !clientID.isEmpty else { done(nil); return }
        token(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID], done: done)
    }

    private func get(_ path: String, _ query: [URLQueryItem], done: @escaping ([String: Any]?) -> Void) {
        withToken { token in
            guard let token = token else { done(nil); return }
            var c = URLComponents(string: "https://api.spotify.com/v1" + path)!
            c.queryItems = query
            var req = URLRequest(url: c.url!, timeoutInterval: 10)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            URLSession.shared.dataTask(with: req) { data, _, _ in
                let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                DispatchQueue.main.async { done(json) }
            }.resume()
        }
    }

    /// Whether this login may see what plays next; logins made before the row of covers may not
    static var queueAllowed: Bool {
        get { UserDefaults.standard.bool(forKey: "spotifyQueue") }
        set { UserDefaults.standard.set(newValue, forKey: "spotifyQueue") }
    }

    /// The song after `uri` and its cover; nothing while Spotify still reports another current song
    func next(after uri: String, done: @escaping (_ uri: String?, _ cover: String?) -> Void) {
        get("/me/player/queue", []) { j in
            let n = Self.next(in: j, after: uri)
            done(n?.uri, n?.cover)
        }
    }

    static func next(in j: [String: Any]?, after uri: String) -> (uri: String, cover: String)? {
        guard (j?["currently_playing"] as? [String: Any])?["uri"] as? String == uri,
              let n = (j?["queue"] as? [[String: Any]])?.first, let u = n["uri"] as? String,
              let images = (n["album"] as? [String: Any])?["images"] as? [[String: Any]],
              let cover = images.first?["url"] as? String else { return nil }
        return (u, cover)
    }

    enum Kind: String { case track, album, playlist, artist, liked }

    /// Where "another track" comes from: the same album, the same artist, or either at random
    enum Scope: String { case any, album, artist }

    /// A random different track by the same artist or from the same album as `trackURI`
    func another(than trackURI: String, scope: Scope, done: @escaping (_ uri: String?, _ name: String?) -> Void) {
        guard trackURI.hasPrefix("spotify:track:") else { done(nil, nil); return }
        let id = String(trackURI.dropFirst("spotify:track:".count))
        get("/tracks/\(id)", []) { [weak self] json in
            guard let self = self, let json = json, json["error"] == nil else { done(nil, nil); return }
            let album = json["album"] as? [String: Any]
            let albumID = album?["id"] as? String
            let albumSize = album?["total_tracks"] as? Int ?? 0
            let artist = (json["artists"] as? [[String: Any]])?.first
            let artistID = artist?["id"] as? String
            let artistName = artist?["name"] as? String ?? ""
            let current = (json["name"] as? String ?? "").lowercased()

            func pick(_ items: [[String: Any]], needArtist: Bool) -> (String, String)? {
                let ok = items.filter { t in
                    guard let tid = t["id"] as? String, tid != id, t["uri"] is String else { return false }
                    if (t["name"] as? String ?? "").lowercased() == current { return false }   // another version of the same song
                    if needArtist, let aid = artistID {
                        return (t["artists"] as? [[String: Any]])?.contains { $0["id"] as? String == aid } ?? false
                    }
                    return true
                }
                guard let t = ok.randomElement(), let uri = t["uri"] as? String else { return nil }
                let names = (t["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", ") ?? artistName
                return (uri, "\(t["name"] as? String ?? "") — \(names)")
            }
            func fromAlbum(orElse next: (() -> Void)?) {
                guard let aid = albumID, albumSize > 1 else { next?() ?? done(nil, nil); return }
                self.get("/albums/\(aid)/tracks", [URLQueryItem(name: "limit", value: "50")]) { j in
                    if let r = pick(j?["items"] as? [[String: Any]] ?? [], needArtist: false) { done(r.0, r.1) }
                    else if let next = next { next() } else { done(nil, nil) }
                }
            }
            func fromArtist(orElse next: (() -> Void)?) {
                guard !artistName.isEmpty else { next?() ?? done(nil, nil); return }
                // Search results are paged; a random page gives variety, page one is the fallback
                let q = "artist:\"\(artistName)\""
                func search(_ offset: Int, then: @escaping () -> Void) {
                    self.get("/search", [URLQueryItem(name: "q", value: q), URLQueryItem(name: "type", value: "track"),
                                         URLQueryItem(name: "limit", value: "10"), URLQueryItem(name: "offset", value: String(offset))]) { j in
                        let items = (j?["tracks"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
                        if let r = pick(items, needArtist: true) { done(r.0, r.1) } else { then() }
                    }
                }
                let offset = [0, 10, 20].randomElement()!
                search(offset) {
                    if offset > 0 { search(0) { next?() ?? done(nil, nil) } } else { next?() ?? done(nil, nil) }
                }
            }
            switch scope {
            case .album: fromAlbum(orElse: { fromArtist(orElse: nil) })
            case .artist: fromArtist(orElse: { fromAlbum(orElse: nil) })
            case .any:
                if Bool.random() { fromAlbum(orElse: { fromArtist(orElse: nil) }) }
                else { fromArtist(orElse: { fromAlbum(orElse: nil) }) }
            }
        }
    }

    private var userID: String?
    private var myPlaylists: [(name: String, uri: String)]?
    private var myPlaylistsAt = Date.distantPast

    static func norm(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The user's playlists (up to 200), cached for 10 minutes
    /// Names the speech recognizer should expect (own playlists), if already loaded
    var knownPlaylistNames: [String] { (myPlaylists ?? []).prefix(60).map { $0.name } }

    private func loadMyPlaylists(done: @escaping ([(name: String, uri: String)]) -> Void) {
        if let p = myPlaylists, Date().timeIntervalSince(myPlaylistsAt) < 600 { done(p); return }
        var all: [(name: String, uri: String)] = []
        func page(_ offset: Int) {
            get("/me/playlists", [URLQueryItem(name: "limit", value: "50"), URLQueryItem(name: "offset", value: String(offset))]) { json in
                let items = (json?["items"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
                for p in items { if let n = p["name"] as? String, let u = p["uri"] as? String { all.append((n, u)) } }
                if items.count == 50 && offset < 150 { page(offset + 50) } else {
                    self.myPlaylists = all; self.myPlaylistsAt = Date(); done(all)
                }
            }
        }
        page(0)
    }

    /// Best of the user's playlists for a spoken name: exact, then one name containing the other
    private func matchMine(_ query: String, in list: [(name: String, uri: String)]) -> (name: String, uri: String)? {
        let q = Self.norm(query)
        guard !q.isEmpty else { return nil }
        if let p = list.first(where: { Self.norm($0.name) == q }) { return p }
        if let p = list.first(where: { Self.norm($0.name).contains(q) }) { return p }
        return list.first { let n = Self.norm($0.name); return n.count >= 3 && q.contains(n) }
    }

    /// URI and display name of the best match. Liked songs and the user's own playlists come first.
    /// Comparable form of a name: "Франк Синатра" and "Frank Sinatra", "Металлика" and "Metallica" come out alike
    static func sound(_ name: String) -> String {
        var s = (name.applyingTransform(.toLatin, reverse: false) ?? name)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        for (a, b) in [("oo", "u"), ("ee", "i"), ("ph", "f"), ("ck", "k"), ("x", "ks"), ("c", "k"), ("q", "k"), ("w", "v"), ("y", "i"), ("j", "i"), ("ei", "ai")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        var out = ""
        for ch in s where ch.isLetter || ch.isNumber { if ch != out.last { out.append(ch) } }
        return out
    }

    /// The same name, allowing one different letter in five (case endings, spelling)
    static func sameName(_ a: String, _ b: String) -> Bool {
        let x = Array(sound(a)), y = Array(sound(b))
        guard !x.isEmpty, !y.isEmpty else { return false }
        let allowed = min(x.count, y.count) / 5
        guard abs(x.count - y.count) <= allowed else { return false }
        return distance(x, y) <= allowed
    }

    // What Spotify puts first need not be what was asked for: "тул парабола" gave a Kazakh song before
    // "Parabola" by Tool. So the answers are compared with the phrase by sound

    private static func isCyrillic(_ s: String) -> Bool { s.range(of: "\\p{Cyrillic}", options: .regularExpression) != nil }

    /// Other spellings to search for: a Russian phrase in Latin letters, "тул" also as "tool"
    static func spellings(_ query: String) -> [String] {
        guard isCyrillic(query), let t = query.applyingTransform(.toLatin, reverse: false) else { return [] }
        let latin = t.folding(options: .diacriticInsensitive, locale: nil).lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
        let long = latin.replacingOccurrences(of: "u", with: "oo")
        return long == latin ? [latin] : [long, latin]
    }

    // "Seven Words" is said, "7 Words" is written: numbers are compared as digits, whatever they look like
    private static let numbers: [(String, [String])] = [
        ("1", ["one", "один", "одна", "ван"]), ("2", ["two", "два", "две"]), ("3", ["three", "три"]), ("4", ["four", "четыре"]),
        ("5", ["five", "пять", "файв"]), ("6", ["six", "шесть", "сикс"]), ("7", ["seven", "семь", "севен"]), ("8", ["eight", "восемь", "эйт"]),
        ("9", ["nine", "девять", "найн"]), ("10", ["ten", "десять"]), ("11", ["eleven", "одиннадцать"]), ("12", ["twelve", "двенадцать"]),
        ("20", ["twenty", "двадцать"]), ("100", ["hundred", "сто"]), ("1000", ["thousand", "тысяча"])]
    private static let digit = Dictionary(numbers.flatMap { n in n.1.map { ($0, n.0) } }, uniquingKeysWith: { a, _ in a })

    static func digits(_ s: String) -> String { norm(s).split(separator: " ").map { digit[String($0)] ?? String($0) }.joined(separator: " ") }

    /// The same phrase with its numbers written the other way, to search for as well; nil without numbers
    static func twin(_ query: String) -> String? {
        let words = norm(query).split(separator: " ").map(String.init)
        if words.contains(where: { digit[$0] != nil }) { return digits(query) }
        let russian = isCyrillic(query)
        let spelled = words.map { w in numbers.first { $0.0 == w }.map { $0.1[russian ? $0.1.firstIndex(where: isCyrillic) ?? 0 : 0] } ?? w }
        return spelled == words ? nil : spelled.joined(separator: " ")
    }

    /// Both searches in turn, each song once
    static func woven(_ a: [[String: Any]], _ b: [[String: Any]]) -> [[String: Any]] {
        var seen = Set<String>(), out: [[String: Any]] = []
        for i in 0..<max(a.count, b.count) {
            for l in [a, b] where i < l.count { if let u = l[i]["uri"] as? String, seen.insert(u).inserted { out.append(l[i]) } }
        }
        return out
    }

    static func distance(_ x: [Character], _ y: [Character]) -> Int {
        guard !x.isEmpty, !y.isEmpty else { return max(x.count, y.count) }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var diag = row[0]
            row[0] = i
            for j in 1...y.count {
                let up = row[j]
                row[j] = min(up + 1, row[j - 1] + 1, diag + (x[i - 1] == y[j - 1] ? 0 : 1))
                diag = up
            }
        }
        return row[y.count]
    }

    /// The title as people say it: "Bohemian Rhapsody - Remastered 2011" and "Let It Snow! Let It Snow! Let It
    /// Snow! (with …)" lost to little-known songs called exactly that. A remix or a live version stays what it is
    static func spoken(_ name: String) -> String {
        var s = name
        if let r = name.range(of: "\\s*[(\\[].*$|\\s+-\\s.*$", options: .regularExpression), r.lowerBound > name.startIndex,
           norm(String(name[r])).range(of: "\\b(live|remix|mix|karaoke|cover|instrumental|sped|slowed|nightcore|acoustic|reprise|demo|tribute|originally|famous|style|кавер|ремикс|караоке|минус|концерт)", options: .regularExpression) == nil {
            s = String(name[..<r.lowerBound])
        }
        let w = norm(s).split(separator: " ")
        for n in 1..<max(w.count / 2 + 1, 1) where n > 1 && w.count % n == 0 && w.indices.allSatisfy({ w[$0] == w[$0 % n] }) {
            return w[..<n].joined(separator: " ")            // one word twice is a title of its own: "Bye Bye"
        }
        return s
    }

    /// 0...1: how much of the phrase is found in the name, the artists and the album
    static func fit(_ phrase: String, _ item: [String: Any]) -> Double {
        let query = digits(phrase), full = item["name"] as? String ?? "", name = digits(full)
        let artists = (item["artists"] as? [[String: Any]])?.compactMap { ($0["name"] as? String).map(digits) } ?? []
        let lead = artists.first ?? ""
        // The whole name, alone or with the artist: the more exact, the better ("Parabola", not "Parabol")
        let asked = Array(sound(query))
        var whole = 0.0
        let short = digits(spoken(full))
        for n in [name, name + lead, lead + name, short, short + lead, lead + short] where sameName(n, query) {
            let s = Array(sound(n))
            whole = max(whole, 1 - Double(distance(asked, s)) / Double(max(asked.count, s.count)))
        }
        if whole > 0 { return whole }
        func words(_ s: String) -> [[Character]] { norm(s).split(separator: " ").map { Array(sound(String($0))) }.filter { !$0.isEmpty } }
        let album = (item["album"] as? [String: Any])?["name"] as? String ?? ""
        let there: [[Character]] = words(name) + words(artists.joined(separator: " ")) + words(album)
        var sum = 0.0, all = 0.0
        for w in words(query) {
            var best = 0.0
            for h in there {
                let longer = Double(max(w.count, h.count)), wrong = Double(distance(w, h))
                best = max(best, 1 - wrong / longer)
            }
            all += Double(w.count)
            if best >= 0.6 { sum += Double(w.count) * best }
        }
        return all > 0 ? 0.97 * sum / all : 0
    }

    /// The answer closest to the phrase; of equally close ones the first, unless another is far better known
    static func closest(_ query: String, _ items: [[String: Any]]) -> (item: [String: Any], fit: Double)? {
        let all = items.filter { $0["uri"] is String }.map { (item: $0, fit: fit(query, $0)) }
        guard let top = all.map({ $0.fit }).max() else { return nil }
        let pool = all.filter { $0.fit >= top - 0.01 }
        let known = { (i: [String: Any]) in i["popularity"] as? Int ?? 0 }
        guard let first = pool.first, let star = pool.max(by: { known($0.item) < known($1.item) }) else { return nil }
        return known(star.item) >= known(first.item) + 20 ? star : first
    }

    /// When nothing sounds like the phrase: Spotify's first answer, unless it is plainly another song. It knows
    /// Russian names of foreign artists, so a foreign one may be right, while a Cyrillic one would have matched
    static func fallback(_ query: String, _ items: [[String: Any]]) -> [String: Any]? {
        guard isCyrillic(query) else { return items.first { $0["uri"] is String } }
        return items.first { i in
            let names = [i["name"] as? String ?? ""] + ((i["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? [])
            return i["uri"] is String && !names.contains(where: isCyrillic)
        }
    }

    /// A bare name was said ("вруби Франк Синатра"): the artist, when it is really an artist's name and
    /// not a song that some little-known artist happens to share its name with ("Numb")
    static func artist(named query: String, artists: [[String: Any]], tracks: [[String: Any]]) -> [String: Any]? {
        let cyrillic = { (s: String) in s.range(of: "\\p{Cyrillic}", options: .regularExpression) != nil }
        return artists.prefix(5).first { a in
            guard let id = a["id"] as? String, let name = a["name"] as? String, a["uri"] is String,
                  sameName(name, query) else { return false }
            let own = tracks.prefix(10).filter { t in
                (t["artists"] as? [[String: Any]])?.contains { $0["id"] as? String == id } ?? false
            }.count
            // Spotify itself linked the Russian spelling to a foreign name: it knows the artist well
            return own >= 3 || (a["popularity"] as? Int ?? 0) >= 50 || (cyrillic(query) && !cyrillic(name))
        }
    }

    // MARK: Joint songs ("фит Макана и Big Baby Tape")

    /// Two artists named with "feat" or "плюс" between them
    static func pair(_ query: String) -> (String, String)? {
        guard let r = " \(query) ".range(of: " (feat|ft|featuring|фит|плюс|plus|\\+) ", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let q = " \(query) "
        let a = q[..<r.lowerBound].trimmingCharacters(in: .whitespaces), b = q[r.upperBound...].trimmingCharacters(in: .whitespaces)
        return a.isEmpty || b.isEmpty ? nil : (a, b)
    }

    private static func likeness(_ a: String, _ b: String) -> Double {
        let x = Array(sound(a)), y = Array(sound(b))
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return 1 - Double(distance(x, y)) / Double(max(x.count, y.count))
    }

    /// Whether `said` is this artist's name and not a name with a song's title after it
    static func isArtist(_ said: String, _ name: String) -> Bool {
        if sameName(said, name) { return true }
        let count = { (s: String) in norm(s).split(separator: " ").count }
        return count(name) >= count(said) && (likeness(said, name) >= 0.6 || fit(said, ["name": name]) >= 0.6)
    }

    private static func artists(of track: [String: Any]) -> [(id: String, name: String)] {
        (track["artists"] as? [[String: Any]] ?? []).compactMap { a in
            guard let id = a["id"] as? String, let name = a["name"] as? String else { return nil }
            return (id, name)
        }
    }

    /// Only two artists were named, without "feat": they are found together on one of the songs
    static func duet(_ query: String, _ tracks: [[String: Any]]) -> [(id: String, name: String)]? {
        let joiners: Set<String> = ["и", "с", "х", "x", "and", "with"]
        let said = norm(query).split(separator: " ").map(String.init).filter { !joiners.contains($0) }.joined(separator: " ")
        if tracks.contains(where: { sameName($0["name"] as? String ?? "", query) }) { return nil }   // it is a title
        for t in tracks {
            let all = artists(of: t)
            for a in all {
                for b in all where a.id != b.id && likeness(said, a.name + b.name) >= 0.8 { return [a, b] }
            }
        }
        return nil
    }

    /// "Песня (Remix) [feat. X]" and "Песня" are one song
    static func songKey(_ track: [String: Any]) -> String {
        let name = (track["name"] as? String ?? "").replacingOccurrences(of: "\\s*[(\\[].*$|\\s+-\\s.*$", with: "", options: .regularExpression)
        return name.isEmpty ? norm(track["name"] as? String ?? "") : norm(name)
    }

    /// Joint songs already played for a pair, until the app quits: the same request brings another one
    private var played: [String: [String]] = [:]

    /// A random joint song that was not played yet; when all were, they start over, but not with the last one
    private func fresh(_ key: String, _ tracks: [[String: Any]]) -> [String: Any]? {
        let before = played[key] ?? []
        var left = tracks.filter { !before.contains(Self.songKey($0)) }
        if left.isEmpty {
            left = tracks.filter { Self.songKey($0) != before.last }
            played[key] = before.last.map { [$0] }
        }
        guard let t = left.randomElement() ?? tracks.first else { return nil }
        played[key, default: []].append(Self.songKey(t))
        return t
    }

    private func artists(called said: String, done: @escaping ([(id: String, name: String)]) -> Void) {
        func look(_ spellings: [String]) {
            guard let q = spellings.first else { done([]); return }
            get("/search", [URLQueryItem(name: "q", value: q), URLQueryItem(name: "type", value: "artist"),
                            URLQueryItem(name: "limit", value: "5")]) { j in
                let items = ((j?["artists"] as? [String: Any])?["items"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
                let fits = Self.artists(of: ["artists": items]).filter { Self.isArtist(said, $0.name) }
                if fits.isEmpty { look(Array(spellings.dropFirst())) } else { done(fits) }
            }
        }
        look([said] + Self.spellings(said))
    }

    /// A song with one of `a` and one of `b` on it; nil when there is none
    private func joint(_ a: [(id: String, name: String)], _ b: [(id: String, name: String)], done: @escaping ([String: Any]?) -> Void) {
        guard let x = a.first?.name, let y = b.first?.name else { done(nil); return }
        let first = Set(a.map { $0.id }), second = Set(b.map { $0.id })
        let exact = "artist:\"\(x)\" artist:\"\(y)\"", plain = "\(x) \(y)"
        let pages = [(exact, 0), (exact, 10), (exact, 20), (plain, 0), (plain, 10)]
        var found: [[String: Any]] = [], keys = Set<String>(), waiting = pages.count
        for (q, offset) in pages {
            get("/search", [URLQueryItem(name: "q", value: q), URLQueryItem(name: "type", value: "track"),
                            URLQueryItem(name: "limit", value: "10"), URLQueryItem(name: "offset", value: String(offset))]) { j in
                let items = ((j?["tracks"] as? [String: Any])?["items"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
                for t in items where t["uri"] is String {
                    let ids = Set(Self.artists(of: t).map { $0.id })
                    guard ids.count > 1, !ids.isDisjoint(with: first), !ids.isDisjoint(with: second) else { continue }
                    if keys.insert(Self.songKey(t)).inserted { found.append(t) }
                }
                waiting -= 1
                if waiting == 0 { done(self.fresh([x, y].sorted().joined(separator: "|"), found)) }
            }
        }
    }

    /// Without the answers the user turned down and without other versions of the same songs
    static func without(_ uris: [String], _ items: [[String: Any]]) -> [[String: Any]] {
        guard !uris.isEmpty else { return items }
        let who = { (i: [String: Any]) in songKey(i) + "|" + (artists(of: i).first?.name ?? "") }
        let bad = Set(items.filter { uris.contains($0["uri"] as? String ?? "") }.map(who))
        return items.filter { !uris.contains($0["uri"] as? String ?? "") && !bad.contains(who($0)) }
    }

    // MARK: When it is not clear which song was meant

    struct Option: Equatable {
        let uri: String, title: String, artist: String
    }
    /// Ask instead of guessing (a checkbox in the settings)
    static var asks: Bool {
        get { UserDefaults.standard.object(forKey: "voiceAsks") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "voiceAsks") }
    }

    /// Up to three songs to choose from: they fit the phrase equally well, but different people sing them.
    /// Empty when one of them is plainly the one. `again`: the first guess was already turned down
    static func doubt(_ query: String, _ items: [[String: Any]], again: Bool = false) -> [Option] {
        let all = items.filter { $0["uri"] is String }.map { (item: $0, fit: fit(query, $0)) }
        guard let top = all.map({ $0.fit }).max() else { return [] }
        let lead = { (i: [String: Any]) in ((i["artists"] as? [[String: Any]])?.first?["name"] as? String) ?? "" }
        var pool: [[String: Any]]
        if top >= 0.6 { pool = all.filter { $0.fit >= max(top - (again ? 0.15 : 0.02), 0.6) }.map { $0.item } }
        else {
            // Nothing sounds like the phrase: what Spotify found, as in fallback()
            let foreign = { (i: [String: Any]) in !isCyrillic((i["name"] as? String ?? "") + lead(i)) }
            pool = all.filter { $0.fit >= 0.35 || !isCyrillic(query) || foreign($0.item) }.map { $0.item }
        }
        var seen = Set<String>()
        pool = pool.filter { seen.insert(norm(lead($0))).inserted }
        guard pool.count > 1, let first = pool.first else { return [] }
        if !again, top >= 0.6 {
            let known = pool.map { $0["popularity"] as? Int ?? 0 }.sorted(by: >)
            if known[0] >= known[1] + 20 { return [] }
            // The one whose songs fill the answers is the one known for it
            let share = { (n: String) in items.filter { lead($0) == n }.count }
            let own = share(lead(first))
            if own >= 2, own >= 2 * (pool.dropFirst().map { share(lead($0)) }.max() ?? 0) { return [] }
        }
        return pool.prefix(3).map { Option(uri: $0["uri"] as? String ?? "", title: $0["name"] as? String ?? "", artist: lead($0)) }
    }

    enum Pick: Equatable { case option(Int), cancel, unknown }

    /// The answer to "which one?": "вторую", "Синатру", "давай Дина Мартина", "отмена"
    static func pick(_ phrase: String, _ options: [Option]) -> Pick {
        let filler: Set<String> = ["версию", "версия", "песню", "песня", "трек", "вариант", "включи", "поставь", "вруби", "давай", "хочу", "мне", "от", "вот",
                                   "эту", "этот", "ту", "тот", "где", "поет", "которую", "который", "которая", "ну", "бро", "пожалуйста", "номер", "под", "же",
                                   "the", "by", "one", "version", "song", "track", "play", "please", "number", "from", "i", "want"]
        let said = norm(phrase).split(separator: " ").map(String.init), words = said.filter { !filler.contains($0) }
        let has = { (starts: [String]) in (words.isEmpty ? said : words).contains { w in starts.contains { w.hasPrefix($0) } } }
        // By name: the words that are found in one option and not in the others
        let scores = options.map { o -> Double in
            let there = norm(o.artist + " " + o.title).split(separator: " ").map(String.init)
            return words.filter { $0.count > 2 }.reduce(0) { sum, w in
                let best = there.filter { $0.count > 2 }.map { likeness(w, $0) }.max() ?? 0
                return sum + (best >= 0.65 ? best * Double(w.count) : 0)
            }
        }
        if let best = scores.max(), best > 0, scores.filter({ $0 > best - 0.5 }).count == 1,
           best >= 0.5 * Double(words.reduce(0) { $0 + $1.count }) { return .option(scores.firstIndex(of: best)!) }
        if words.count <= 1 {            // a number among other words may belong to a title: "Only One"
            for (i, w) in [["перв", "1", "first"], ["втор", "2", "second"], ["трет", "3", "third"]].enumerated() where has(w) { return i < options.count ? .option(i) : .unknown }
            for (i, w) in [["один", "одна", "one"], ["два", "две", "two"], ["три", "three"]].enumerated() where (words.isEmpty ? said : words).contains(where: w.contains) { return i < options.count ? .option(i) : .unknown }
            if has(["последн", "last"]) { return .option(options.count - 1) }
            if has(["люб", "неважно", "any", "whatever"]) { return .option(0) }
            if has(["отмен", "никак", "ничего", "нет", "стоп", "хватит", "cancel", "none", "nothing", "stop"]) || said.contains("no") { return .cancel }
        }
        if words.count <= 4, ["не надо", "не нужно", "не включай", "never mind"].contains(where: norm(phrase).contains) { return .cancel }
        if words.count <= 4, ["все равно", "без разницы"].contains(where: norm(phrase).contains) { return .option(0) }
        return .unknown
    }

    /// `ask`: called instead of `done` when several songs fit the phrase equally well
    func find(_ kind: Kind, _ query: String, mine: Bool = false, own: Bool = false, except: [String] = [], ask: (([Option]) -> Void)? = nil,
              done: @escaping (_ uri: String?, _ name: String?) -> Void) {
        if kind == .liked {
            let play = { (id: String) in done("spotify:user:\(id):collection", tr("Любимые треки")) }
            if let id = userID { play(id); return }
            get("/me", []) { json in
                guard let id = json?["id"] as? String else { done(nil, nil); return }
                self.userID = id
                play(id)
            }
            return
        }
        let duo = kind == .track && !mine ? Self.pair(query) : nil
        let playJoint = { (t: [String: Any]) in
            done(t["uri"] as? String, "\(t["name"] as? String ?? query) — " + Self.artists(of: t).map { $0.name }.joined(separator: ", "))
        }
        let search = {
            let type = kind.rawValue
            let bareName = kind == .track && own && !mine       // neither "песню" nor "артиста" was said
            self.get("/search", [URLQueryItem(name: "q", value: query),
                                 URLQueryItem(name: "type", value: bareName ? "artist,track" : type),
                                 URLQueryItem(name: "limit", value: "10")]) { json in
                func list(_ t: String) -> [[String: Any]] {
                    ((json?[t + "s"] as? [String: Any])?["items"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
                }
                let items = Self.without(except, list(type)), again = !except.isEmpty
                if bareName, let a = Self.artist(named: query, artists: Self.without(except, list("artist")), tracks: items) {
                    done(a["uri"] as? String, a["name"] as? String)
                    return
                }
                if kind == .track, duo == nil, let two = Self.duet(query, items) {
                    self.joint([two[0]], [two[1]]) { t in playJoint(t ?? items[0]) }
                    return
                }
                func play(_ best: [String: Any]?) {
                    guard let best = best, let uri = best["uri"] as? String else { done(nil, nil); return }
                    var name = best["name"] as? String ?? query
                    if let artists = best["artists"] as? [[String: Any]], let a = artists.first?["name"] as? String {
                        name += " — " + a
                    }
                    done(uri, name)
                }
                // Names of other people's playlists say little
                if kind == .playlist { play(items.first); return }
                func look(_ spellings: [String], _ known: [[String: Any]]) {
                    let left = Self.without(except, known), best = Self.closest(query, left)
                    let sure = best.map { $0.fit >= 0.85 } ?? false
                    if sure || spellings.isEmpty, kind == .track, let ask = ask {
                        let options = Self.doubt(query, left, again: again)
                        if !options.isEmpty { ask(options); return }
                    }
                    if let b = best, sure || (spellings.isEmpty && b.fit >= (again ? 0.3 : 0.6)) { play(b.item); return }
                    guard let next = spellings.first else { play(Self.fallback(query, items)); return }
                    self.get("/search", [URLQueryItem(name: "q", value: next), URLQueryItem(name: "type", value: type),
                                         URLQueryItem(name: "limit", value: "10")]) { j in
                        let more = ((j?[type + "s"] as? [String: Any])?["items"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
                        look(Array(spellings.dropFirst()), known + more)
                    }
                }
                guard let other = Self.twin(query) else { look(Self.spellings(query), items); return }
                self.get("/search", [URLQueryItem(name: "q", value: other), URLQueryItem(name: "type", value: type),
                                     URLQueryItem(name: "limit", value: "10")]) { j in
                    let more = ((j?[type + "s"] as? [String: Any])?["items"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
                    look(Self.spellings(query), Self.woven(items, more))
                }
            }
        }
        if let (a, b) = duo {
            artists(called: a) { first in
                self.artists(called: b) { second in
                    self.joint(first, second) { t in t.map(playJoint) ?? search() }
                }
            }
            return
        }
        // Playlists, "my …" and phrases without a kind: the user's own playlists win
        guard kind == .playlist || own else { search(); return }
        loadMyPlaylists { list in
            if let p = self.matchMine(query, in: list.filter { !except.contains($0.uri) }) { done(p.uri, p.name) }
            else if mine && kind == .track {
                // "my X" that is not a playlist name: search it as a playlist after all
                self.find(.playlist, query, except: except, ask: ask, done: done)
            } else { search() }
        }
    }

    private static func random(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var bytes = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &bytes)
        return String(bytes.map { chars[Int($0) % chars.count] })
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: Commands

enum VoiceCommand: Equatable {
    case pause, resume, next, previous, like
    /// "нет, это другой трек": the last request again, without what was played for it
    case wrong
    /// "вруби другой трек": a random other song by this artist or from this album
    case another(SpotifyAPI.Scope)
    /// mine: said "мой/my"; own: check the user's playlists first (no explicit kind was said)
    case play(SpotifyAPI.Kind, String, mine: Bool, own: Bool)

    /// What was asked for last, for corrections such as "нет, артиста"
    struct Last: Equatable {
        let query: String
        let kind: SpotifyAPI.Kind
    }

    /// "Нет, это другой трек", "не то", "не Макан, а Моргенштерн"
    private static func rejection(_ phrase: String, last: Last) -> VoiceCommand? {
        let t = phrase.lowercased().replacingOccurrences(of: "ё", with: "е").components(separatedBy: CharacterSet.punctuationCharacters).joined()
        let words = t.split(separator: " ").map(String.init), s = " " + words.joined(separator: " ") + " "
        let no = s.range(of: "^ (нет|неа|no|nope|wrong) | (не|это не) (то|та|тот|ту|так|такой|такую) | (not|isnt) (that|this|it) | неправильн| ошибся | ошиблась ", options: .regularExpression) != nil
        let meant = s.contains(" в виду ") || s.contains(" i meant ")
        guard no || meant || s.hasPrefix(" не ") || s.hasPrefix(" not ") else { return nil }
        // "не Макан, а Моргенштерн": what follows "а"; "не песню, а артиста" is understood further on
        if let m = s.range(of: "^ (нет |no )?(не|not) .+? (а|but) ", options: .regularExpression),
           s.range(of: "^ (нет |no )?(не|not) (the )?(песню|трек|альбом|плейлист|артиста|группу|исполнителя|song|track|album|playlist|artist) ", options: .regularExpression) == nil {
            let rest = s[m.upperBound...].trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty, !rest.hasPrefix("друг") { return .play(last.kind == .liked ? .track : last.kind, rest, mine: false, own: true) }
        }
        let other = s.range(of: " (друг(ой|ую|ая|ое)|different|another|other) ", options: .regularExpression) != nil
        let song = s.range(of: " (песн[а-я]+|трек[а-я]*|song|track) ", options: .regularExpression) != nil
        let empty: Set<String> = ["нет", "неа", "не", "это", "то", "та", "тот", "ту", "так", "такой", "такую", "этот", "эту", "эта", "другой", "другую",
                                  "другая", "другое", "трек", "трека", "песня", "песню", "песни", "включи", "включил", "включила", "включал", "поставь",
                                  "поставил", "поставила", "ставил", "ставила", "вруби", "врубил", "давай", "чтобы", "чтоб", "ты", "он", "она", "я",
                                  "имел", "имела", "имею", "в", "виду", "хотел", "хотела", "просил", "просила", "мне", "нужен", "нужна", "нужно",
                                  "совсем", "вообще", "ну", "бро", "неправильно", "неправильный", "неправильная", "ошибся", "ошиблась", "а", "же",
                                  "no", "nope", "wrong", "not", "isnt", "that", "this", "it", "is", "its", "one", "song", "track", "different",
                                  "another", "other", "i", "meant", "mean", "want", "the", "play", "thats"]
        guard !s.contains(" не нужно "), words.allSatisfy({ empty.contains($0) }), no || other else { return nil }
        // An artist, an album or a playlist was played, but a song was meant
        if song, last.kind == .artist || last.kind == .album || last.kind == .playlist { return .play(.track, last.query, mine: false, own: false) }
        return .wrong
    }

    /// "Скинь какой-нибудь фит Макана и Big Baby Tape", "ещё один фит": the query is "макана feat big baby tape"
    private static func joint(_ phrase: String, last: Last?) -> VoiceCommand? {
        let feat = " (фит|фита|фиты|фитов|фитом|фитик|feat|feats|ft|featuring|коллаб|коллабу|совместку|совместный|совместную|совместное) "
        guard phrase.range(of: feat, options: .regularExpression) != nil else { return nil }
        let filler: Set<String> = ["включи", "поставь", "запусти", "сыграй", "играй", "давай", "врубай", "вруби", "скинь", "кинь", "найди",
                                   "play", "мне", "еще", "один", "одну", "другой", "другую", "другое", "какойнибудь", "какуюнибудь", "какойто",
                                   "нибудь", "какой", "любой", "любую", "у", "них", "их", "песню", "трек", "песня", "пожалуйста", "another", "any",
                                   "a", "song", "track", "между", "от", "by"]
        let joiners: Set<String> = ["и", "с", "со", "плюс", "+", "х", "x", "and", "with", "plus"]
        func clean(_ s: Substring) -> [String] {
            var w = s.split(separator: " ").map(String.init).filter { !filler.contains($0) }
            while let f = w.first, joiners.contains(f) { w.removeFirst() }
            while let l = w.last, joiners.contains(l) { w.removeLast() }
            return w
        }
        let r = phrase.range(of: feat, options: .regularExpression)!
        let left = clean(phrase[..<r.lowerBound]), right = clean(phrase[r.upperBound...])
        var q = (left + right).joined(separator: " ")
        if q.isEmpty {
            guard let l = last, SpotifyAPI.pair(l.query) != nil else { return .another(.artist) }
            q = l.query
        } else if !left.isEmpty && !right.isEmpty {
            q = left.joined(separator: " ") + " feat " + right.joined(separator: " ")
        } else {
            let all = left + right
            if let i = all.firstIndex(where: { joiners.contains($0) }) {
                q = all[..<i].joined(separator: " ") + " feat " + all[(i + 1)...].joined(separator: " ")
            }
        }
        return .play(.track, q, mine: false, own: SpotifyAPI.pair(q) == nil)
    }

    /// Understands Russian and English phrases
    static func parse(_ phrase: String, last: Last? = nil) -> VoiceCommand? {
        var t = " " + phrase.lowercased().replacingOccurrences(of: "ё", with: "е")
            .components(separatedBy: CharacterSet.punctuationCharacters).joined() + " "
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        // "нет, я имел в виду артиста …": only what follows is the request
        var correction = false
        for m in [" имел в виду ", " имела в виду ", " имею в виду ", " имел ввиду ", " имела ввиду ", " имею ввиду ",
                  " хотел сказать ", " хотела сказать ", " в смысле ", " i meant ", " i mean "] {
            if let r = t.range(of: m, options: .backwards) { t = " " + t[r.upperBound...]; correction = true; break }
        }
        // "не песню, а артиста"
        let kindWord = "(песню|трек|альбом|плейлист|артиста|группу|исполнителя|song|track|album|playlist|artist)"
        if let r = t.range(of: "^ (нет |no )?(не|not) (the )?\(kindWord) (а |but )?(the )?", options: .regularExpression) {
            t = " " + t[r.upperBound...]; correction = true
        } else if let r = t.range(of: "^ (нет|no) (?=(.* )?\(kindWord) )", options: .regularExpression) {
            t = " " + t[r.upperBound...]; correction = true
        }
        if t == " " { return nil }
        // The user's liked songs
        if has([" любимые трек", " любимые песн", " любимую музык", " мои лайк", " лайкнут", " понравивш", " избранн",
                " liked songs", " my likes", " favorite songs", " favourite songs", " favorite tracks", " favourite tracks"]) {
            return .play(.liked, "liked", mine: true, own: true)
        }
        if let feat = joint(t, last: last) { return feat }
        if let last = last, let fixed = rejection(phrase, last: last) { return fixed }
        // Another song by the same artist / from the same album
        if t.split(separator: " ").count <= 7,
           has([" другой ", " другую ", " другое ", " еще что", " ещё что", " еще одну ", " еще песню ", " еще трек ",
                " another ", " something else ", " different "]),
           !has([" плейлист", " playlist"]) {
            if let l = last, SpotifyAPI.pair(l.query) != nil, !has([" альбом", " album"]) { return .play(.track, l.query, mine: false, own: false) }
            if has([" альбом", " album"]) { return .another(.album) }
            if has([" исполнител", " артист", " группы", " него ", " нее ", " них ", " artist", " band"]) { return .another(.artist) }
            return .another(.any)
        }
        let simple = t.split(separator: " ").count <= 3
        if simple {
            if has([" пауз", " стоп", " останови", " pause", " stop"]) { return .pause }
            if has([" следующ", " дальше", " скип", " пропусти", " next", " skip"]) { return .next }
            if has([" предыдущ", " назад", " previous", " back"]) { return .previous }
            if has([" лайк", " нрав", " like"]) { return .like }
            if has([" продолж", " играй ", " resume"]) && !has([" включи "]) { return .resume }
        }
        // Drop the verb, find what to play
        for v in [" включи ", " поставь ", " запусти ", " сыграй ", " играй ", " давай ", " врубай ", " вруби ",
                  " play ", " put on ", " start "] {
            t = t.replacingOccurrences(of: v, with: " ")
        }
        var mine = false
        for w in [" мои ", " мой ", " мою ", " моя ", " моё ", " мое ", " my "] where t.contains(w) {
            mine = true
            t = t.replacingOccurrences(of: w, with: " ")
        }
        var kind = SpotifyAPI.Kind.track
        var explicitKind = false
        let kinds: [(SpotifyAPI.Kind, [String])] = [
            (.album, [" альбом ", " album "]),
            (.playlist, [" плейлист ", " playlist ", " подборку "]),
            (.artist, [" артиста ", " артист ", " исполнителя ", " группу ", " artist ", " band "]),
            (.track, [" песню ", " трек ", " композицию ", " song ", " track "]),
        ]
        outer: for (k, words) in kinds {
            for w in words where t.contains(w) {
                kind = k
                explicitKind = true
                t = t.replacingOccurrences(of: w, with: " ")
                break outer
            }
        }
        if correction { t = t.replacingOccurrences(of: " именно ", with: " ") }
        let q = t.split(separator: " ").joined(separator: " ")
        if let last = last, !mine {
            // "нет, артиста": the same name again, as another kind
            if q.isEmpty, explicitKind, correction || kind != .track { return .play(kind, last.query, mine: false, own: false) }
            // "нет, я имел в виду Франк Синатра" after a song of that name: the artist, and the other way round
            if correction, !explicitKind, SpotifyAPI.sameName(q, last.query) {
                return .play(last.kind == .artist ? .track : .artist, q, mine: false, own: false)
            }
        }
        // No "песню/альбом/…": a name of one of the user's playlists wins over a song search
        return q.isEmpty ? nil : .play(kind, q, mine: mine, own: mine || !explicitKind)
    }
}


// MARK: Claude (optional): free-form requests and text replies

/// With the user's Anthropic API key, the phrase goes to Claude Haiku 5.5, which turns it into a
/// command and a short reply ("поставь что-нибудь бодрое", "что сейчас играет?"). Without a key the
/// local parser above is used. The phrase, the last few commands and the current track's name go to the API.
final class ClaudeBrain {
    static let shared = ClaudeBrain()
    static let model = "claude-haiku-5-5"

    private var keyLoaded = false
    private var keyCache: String?
    var apiKey: String? {
        get {
            if !keyLoaded { keyCache = Keychain.get("anthropic").flatMap(Self.cleanKey); keyLoaded = true }
            return keyCache
        }
        set {
            let clean = newValue.flatMap(Self.cleanKey)
            keyCache = clean; keyLoaded = true
            Keychain.set("anthropic", clean)
        }
    }
    var isOn: Bool { apiKey != nil }

    /// Finds the key in pasted text: quotes, backticks, invisible characters, line breaks and
    /// typographic dashes around or inside it are common. nil when there is no known kind of key,
    /// so that a key is never sent to the wrong service.
    static func cleanKey(_ text: String) -> String? {
        var t = ""
        for u in text.unicodeScalars {
            switch u.properties.generalCategory {
            case .dashPunctuation, .mathSymbol where u == "\u{2212}": t += "-"
            case .control, .format, .lineSeparator, .paragraphSeparator: continue
            default: t.unicodeScalars.append(u)
            }
        }
        guard let r = t.range(of: "sk-(or|ant)-[A-Za-z0-9_-]{16,}", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let key = String(t[r])
        let prefix = key.lowercased().hasPrefix("sk-or-") ? "sk-or-" : "sk-ant-"
        return prefix + key.dropFirst(prefix.count)
    }

    struct Answer {
        let command: VoiceCommand?
        let reply: String
    }

    private static let system = """
    You are the voice assistant of Aitore, a Mac menu bar app that controls the Spotify desktop app. \
    The user spoke one phrase (speech recognition, may contain misheard words). Decide what to do and \
    write a short reply for a small screen.

    Actions: play (search Spotify and play), pause, resume, next, previous, like (like the current \
    track), another (a random different song by the current artist or from the current album: \
    "вруби другой трек", "ещё что-нибудь у них"; kind album = from this album, artist = by this \
    artist, track = either), wrong (the song just turned on for the user's request is not the one they \
    meant and they don't say which one: "нет, это другой трек", "не то", "не та песня"; the app then \
    plays the next match for the same request), none (just answer).
    For play: kind is track, album, playlist, artist, or liked (the user's Liked Songs: "любимые \
    треки", "мои лайки"). query is what to search for, fixing obviously misheard names of artists, \
    albums and songs. mine is true when the user means their own playlist ("мой плейлист …"). For a \
    mood or genre ("что-нибудь бодрое", "music for studying") use kind playlist with a good search \
    query. For other actions set kind to track, query to "" and mine to false.
    A bare name of a singer or band ("вруби Франк Синатра", "Rammstein") means the artist: kind artist. \
    A bare title of a well-known song means kind track. When you can't tell, kind is unclear. Write \
    names in query in their original spelling and basic form ("Франка Синатру" is "Frank Sinatra"). \
    When the user names both a song and its artist, query has both: "Let It Snow Frank Sinatra". When only a \
    title is said and one artist is plainly the best known for it, add that artist and write the title as on \
    the release: "включи Seven Words" is "7 Words Deftones". When several artists are equally known for it, or \
    you are not certain, query is only the title: the app then lets the user choose.
    When the user wants any joint song of two artists ("фит Макана и Big Baby Tape", "Макан плюс Big Baby \
    Tape", "ещё один их фит"), use kind track and the query "MACAN feat Big Baby Tape": only the two names, \
    no title. The app itself picks a different joint song each time, so don't name one in reply.
    Earlier commands, if given, show what the user asked and what happened. Use them to understand \
    corrections and references: "нет, я имел в виду артиста", "не то", "его альбом", "ещё раз". In a \
    correction, never put words like "нет, я имел в виду" into query, and don't repeat the choice \
    that was wrong.
    reply: at most 70 characters, in the language the user spoke, friendly and plain, no emoji. \
    For play, say what you are turning on. For questions about the current track or music, answer \
    in reply with action none. If the request has nothing to do with music, answer briefly with none.
    """

    private static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "enum": ["play", "pause", "resume", "next", "previous", "like", "another", "wrong", "none"]],
            "kind": ["type": "string", "enum": ["track", "album", "playlist", "artist", "liked", "unclear"]],
            "query": ["type": "string"],
            "mine": ["type": "boolean"],
            "reply": ["type": "string"],
        ],
        "required": ["action", "kind", "query", "mine", "reply"],
        "additionalProperties": false,
    ]

    /// OpenRouter keys (sk-or-…) use free models there; other keys go to Anthropic (Claude Haiku 5.5)
    var isOpenRouter: Bool { apiKey?.hasPrefix("sk-or-") ?? false }
    var providerName: String { isOpenRouter ? tr("OpenRouter (бесплатная модель)") : "Claude Haiku 5.5" }
    /// Free models change over time; OpenRouter tries them in order
    static let freeModels = ["z-ai/glm-5.3:free", "nvidia/nemotron-3.5-super-vl:free", "google/gemma-4-31b-it:free"]

    /// done(nil) when the API could not be reached or answered badly: the caller falls back to the local parser
    func interpret(_ phrase: String, nowPlaying: String, earlier: [String], done: @escaping (Answer?, String?) -> Void) {
        guard isOn else { done(nil, nil); return }
        let past = earlier.isEmpty ? "" : "Earlier commands, oldest first:\n" + earlier.map { "- " + $0 }.joined(separator: "\n") + "\n\n"
        let user = past + "Now playing: \(nowPlaying.isEmpty ? "nothing" : nowPlaying)\nPhrase: \(phrase)"
        ask(system: Self.system, user: user, schema: Self.schema, maxTokens: 1500, timeout: 15) { out, error in
            guard let out = out, let action = out["action"] as? String else {
                if error == Self.refused { done(Answer(command: nil, reply: Self.refused), nil) }
                else { done(nil, error ?? tr("непонятный ответ ИИ")) }
                return
            }
            let reply = (out["reply"] as? String) ?? ""
            let query = (out["query"] as? String) ?? ""
            let kind = SpotifyAPI.Kind(rawValue: out["kind"] as? String ?? "track") ?? .track
            let mine = out["mine"] as? Bool ?? false
            let unclear = out["kind"] as? String == "unclear"        // Spotify's search results decide
            let cmd: VoiceCommand?
            switch action {
            case "play": cmd = (query.isEmpty && kind != .liked) ? nil : .play(kind, query, mine: mine, own: mine || unclear)
            case "pause": cmd = .pause
            case "resume": cmd = .resume
            case "next": cmd = .next
            case "previous": cmd = .previous
            case "like": cmd = .like
            case "wrong": cmd = .wrong
            case "another": cmd = .another(kind == .album ? .album : kind == .artist ? .artist : .any)
            default: cmd = nil
            }
            done(Answer(command: cmd, reply: reply), nil)
        }
    }

    static let refused = tr("Не могу с этим помочь")

    /// One question, one JSON object that follows `schema`. Calls back on the main queue.
    func ask(system: String, user: String, schema: [String: Any], maxTokens: Int, timeout: TimeInterval,
             done: @escaping ([String: Any]?, String?) -> Void) {
        guard let key = apiKey else { done(nil, tr("нет API-ключа")); return }
        let openRouter = isOpenRouter
        var req: URLRequest
        let body: [String: Any]
        if openRouter {
            // Not every free model supports a schema: it goes along as text
            let spec = (try? JSONSerialization.data(withJSONObject: schema, options: .sortedKeys)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            req = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!, timeoutInterval: timeout)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("Aitore", forHTTPHeaderField: "X-Title")
            body = [
                "models": Self.freeModels,
                "max_tokens": maxTokens,
                "response_format": ["type": "json_object"],
                "messages": [
                    ["role": "system", "content": system + "\n\nAnswer with only one JSON object that follows this JSON schema:\n" + spec],
                    ["role": "user", "content": user],
                ],
            ]
        } else {
            req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: timeout)
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            body = [
                "model": Self.model,
                "max_tokens": maxTokens,
                "system": system,
                "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]],
                "messages": [["role": "user", "content": user]],
            ]
        }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let who = openRouter ? "OpenRouter" : "Claude"
        URLSession.shared.dataTask(with: req) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async {
                if error != nil { done(nil, tr("нет связи с %@", "\(who)")); return }
                guard code == 200, let json = json else {
                    let msg = ((json?["error"] as? [String: Any])?["message"] as? String) ?? tr("%@ ответил %@", "\(who)", "\(code)")
                    done(nil, code == 401 ? tr("неверный API-ключ") : code == 429 ? tr("лимит бесплатных запросов, попробуйте позже") : msg)
                    return
                }
                let text: String?
                if openRouter {
                    text = ((json["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String
                } else {
                    if (json["stop_reason"] as? String) == "refusal" { done(nil, Self.refused); return }
                    // Structured output arrives as JSON text; thinking blocks (if any) are skipped
                    text = (json["content"] as? [[String: Any]])?.first { $0["type"] as? String == "text" }?["text"] as? String
                }
                // Free models sometimes wrap the JSON in prose or ``` fences: take the outermost {...}
                guard let t = text, let lo = t.firstIndex(of: "{"), let hi = t.lastIndex(of: "}"), lo < hi,
                      let d = String(t[lo...hi]).data(using: .utf8),
                      let out = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { done(nil, tr("непонятный ответ %@", "\(who)")); return }
                done(out, nil)
            }
        }.resume()
    }
}

// MARK: Headphones

/// In headphones the microphone doesn't hear the music, so it needn't be turned down. And opening the
/// microphone of Bluetooth headphones turns them into a phone headset with muffled sound: the Mac's own
/// microphone is used instead
enum Headphones {
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static func transport(_ d: AudioObjectID) -> UInt32 { audioProp(d, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0 }
    private static func isBluetooth(_ d: AudioObjectID) -> Bool { [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport(d)) }

    private static func devices() -> [AudioObjectID] {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr ? ids : []
    }
    private static func hasInput(_ d: AudioObjectID) -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(d, &a, 0, nil, &size) == noErr && size > 0
    }

    /// Does the sound go to headphones: by wire, or Bluetooth with a microphone, which a plain speaker lacks
    static var inUse: Bool {
        guard let out = audioProp(system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)), out != 0 else { return false }
        if transport(out) == kAudioDeviceTransportTypeBuiltIn {
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var source: UInt32 = 0, size = UInt32(4)
            return AudioObjectGetPropertyData(out, &a, 0, nil, &size, &source) == noErr && source == 0x6864_706E       // 'hdpn'
        }
        guard isBluetooth(out) else { return false }
        // Playback and microphone are two devices with one address: "38-C4-…:output" and "38-C4-…:input"
        let address = (audioString(out, kAudioDevicePropertyDeviceUID) ?? "").components(separatedBy: ":")[0]
        return devices().contains { hasInput($0) && (audioString($0, kAudioDevicePropertyDeviceUID) ?? "").components(separatedBy: ":")[0] == address }
    }

    /// The Mac's own microphone, when the chosen one belongs to Bluetooth headphones; nil: leave it as it is.
    /// With the lid closed the Mac's microphone is switched off
    static var betterMicrophone: AudioObjectID? {
        guard let mic = audioProp(system, kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)), isBluetooth(mic) else { return nil }
        let lidOpen = NSScreen.screens.contains { s in
            (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false
        }
        return lidOpen ? devices().first { transport($0) == kAudioDeviceTransportTypeBuiltIn && hasInput($0) } : nil
    }
}

/// Listens to one given microphone and nothing else. AVAudioEngine always opens the default one first, even
/// when it is told to use another, and Bluetooth headphones fall silent for a second or two from that
final class DirectMicrophone {
    private let device: AudioObjectID, queue = DispatchQueue(label: "aitore.microphone", qos: .userInitiated)
    private var proc: AudioDeviceIOProcID?
    private var pending: [Float] = []          // touched only on `queue`

    init(_ device: AudioObjectID) { self.device = device }
    deinit { stop() }

    /// `heard` gets one channel, 1024 samples at a time, on a thread of its own
    func start(_ heard: @escaping (AVAudioPCMBuffer) -> Void) -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamFormat, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var f = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &f) == noErr, f.mSampleRate > 0,
              f.mFormatFlags & kAudioFormatFlagIsFloat != 0, f.mBitsPerChannel == 32,
              let mono = AVAudioFormat(standardFormatWithSampleRate: f.mSampleRate, channels: 1) else { return false }
        let made = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [weak self] _, input, _, _, _ in
            guard let self = self, let b = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).first, let data = b.mData else { return }
            let step = max(Int(b.mNumberChannels), 1), p = data.assumingMemoryBound(to: Float.self)
            for i in stride(from: 0, to: Int(b.mDataByteSize) / 4, by: step) { self.pending.append(p[i]) }
            while self.pending.count >= 1024 {
                guard let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 1024), let to = out.floatChannelData?[0] else { return }
                for i in 0..<1024 { to[i] = self.pending[i] }
                out.frameLength = 1024
                self.pending.removeFirst(1024)
                heard(out)
            }
        }
        guard made == noErr, let p = proc else { return false }
        if AudioDeviceStart(device, p) == noErr { return true }
        stop()
        return false
    }

    func stop() {
        guard let p = proc else { return }
        AudioDeviceStop(device, p)
        AudioDeviceDestroyIOProcID(device, p)
        proc = nil
    }
}

// MARK: Speech

final class VoiceAssistant: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var transcript = ""
    @Published private(set) var status = ""      // shown in the island for a moment after a command

    /// "Which one?": the songs to choose from, by voice or with a click
    @Published private(set) var choices: [SpotifyAPI.Option] = []
    private var choosing: (query: String, except: [String])?
    private var choiceTimer: Timer?

    private let spotify: Player
    /// One of the two is in use while listening
    private var engine: AVAudioEngine?
    private var direct: DirectMicrophone?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTimer: Timer?      // polls the end-of-phrase conditions
    private var maxTimer: Timer?
    // End of phrase is decided from the microphone level as well as from the recognizer's partial
    // results: on-device partial results can lag more than a second behind the voice.
    /// The bars next to the text move with the voice
    let hub = LevelsHub()
    private var shown = [Float](repeating: 0, count: Spectrum.bands)
    private let levelLock = NSLock()
    private var noiseFloor: Float = 0
    private var levelSamples = 0
    private var lastLoud = Date()
    private var lastPartial = Date()
    private var startedAt = Date()
    private var finishing = false
    private var statusTimer: Timer?

    // Short memory: the last commands with what came of them. Kept only while the app runs.
    private var memory: [(at: Date, text: String)] = []
    private var last: (at: Date, what: VoiceCommand.Last)?
    /// The last request as it was made and everything played for it
    private var asked: (kind: SpotifyAPI.Kind, query: String, mine: Bool, own: Bool, tried: [String])?
    private var phrase = ""
    private static let memorySize = 6, memoryAge: TimeInterval = 15 * 60

    private func remember(_ outcome: String) {
        memory.append((Date(), "\"\(phrase)\" -> \(outcome)"))
        memory = memory.suffix(Self.memorySize)
    }
    private var earlier: [String] {
        memory.filter { Date().timeIntervalSince($0.at) < Self.memoryAge }.map { $0.text }
    }

    init(spotify: Player) { self.spotify = spotify }

    func toggle() { listening ? finish() : start() }

    func start() {
        guard !listening else { return }
        SFSpeechRecognizer.requestAuthorization { auth in
            DispatchQueue.main.async {
                guard auth == .authorized else { self.show(tr("Нет доступа к распознаванию речи")); return }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async { ok ? self.begin() : self.show(tr("Нет доступа к микрофону")) }
                }
            }
        }
    }

    private func begin() {
        let lang = Language.isEnglish ? "en-US" : "ru-RU"
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: lang)), rec.isAvailable else {
            show(tr("Распознавание речи недоступно")); return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .search
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }   // audio stays on the Mac
        // Names it should expect: the current artist and album, the user's playlists, command words
        var hints = ["Spotify", "плейлист", "альбом", "любимые треки", "лайк", "следующий трек", "другой трек", "пауза"]
        if !spotify.artist.isEmpty { hints.append(spotify.artist) }
        if !spotify.album.isEmpty { hints.append(spotify.album) }
        hints += SpotifyAPI.shared.knownPlaylistNames
        if !choices.isEmpty {
            hints = choices.map { $0.artist } + ["первую", "вторую", "третью", "отмена"] + choices.flatMap { $0.artist.components(separatedBy: " ") }
        }
        req.contextualStrings = Array(hints.prefix(100))
        request = req

        Self.sound("Tink")                                   // started listening (before the mic opens, so it isn't heard)
        if !Headphones.inUse { spotify.duck(true) }
        levelLock.lock(); noiseFloor = 0; levelSamples = 0; levelLock.unlock()
        lastLoud = Date(); lastPartial = Date(); startedAt = Date()
        finishing = false

        if let mic = Headphones.betterMicrophone {
            let d = DirectMicrophone(mic)
            if d.start({ [weak self, weak req] buf in req?.append(buf); self?.measure(buf) }) { direct = d }
        }
        if direct == nil {
            // A fresh engine each time: an old one remembers the format of the previous microphone, and a tap
            // with a format that no longer fits (headphones connected since) crashes the app
            let engine = AVAudioEngine()
            self.engine = engine
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                self.engine = nil; spotify.duck(false); show(tr("Микрофон не найден")); request = nil; return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self, weak req] buf, _ in
                req?.append(buf)
                self?.measure(buf)
            }
            engine.prepare()
            do { try engine.start() } catch { show(tr("Микрофон не запускается")); cleanup(); return }
        }
        transcript = ""
        status = ""
        listening = true
        task = rec.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self, self.listening else { return }
                if let r = result {
                    let t = r.bestTranscription.formattedString
                    if t != self.transcript { self.transcript = t; self.lastPartial = Date() }
                    if r.isFinal { self.finish() }
                }
                if error != nil && result == nil { self.finish() }
            }
        }
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.checkEnd() }
        maxTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in self?.finish() }
    }

    /// Microphone level (RMS of the first channel); the first ~0.3 s sets the room's noise floor
    private func measure(_ buf: AVAudioPCMBuffer) {
        guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return }
        let n = Int(buf.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += ch[i] * ch[i] }
        let rms = (sum / Float(n)).squareRoot()
        levelLock.lock()
        levelSamples += 1
        if levelSamples <= 12 { noiseFloor = max(noiseFloor, rms) }
        let loud = levelSamples > 12 && rms > max(noiseFloor * 2.5, 0.006), floor = max(noiseFloor, 0.0015)
        levelLock.unlock()
        show(ch, n, floor: floor)
        if loud { DispatchQueue.main.async { self.lastLoud = Date() } }
    }

    /// A buffer lasts up to a tenth of a second: each bar gets a slice of it, the newest in the middle.
    /// Heights in decibels above the noise of the room
    private func show(_ ch: UnsafeMutablePointer<Float>, _ n: Int, floor: Float) {
        let bars = Spectrum.bands, slice = n / bars
        guard slice > 8 else { return }
        let heights = (0..<bars).map { b -> Float in
            var sum: Float = 0
            for i in b * slice..<(b + 1) * slice { sum += ch[i] * ch[i] }
            return min(max((20 * log10f(sqrtf(sum / Float(slice)) / floor + 1e-6) - 5) / 30, 0), 1)
        }
        DispatchQueue.main.async {
            guard self.listening, !self.finishing else { return }
            for b in 0..<bars { self.shown[b] += (heights[b] - self.shown[b]) * (heights[b] > self.shown[b] ? 0.8 : 0.4) }
            self.hub.send(self.shown)
        }
    }

    private func checkEnd() {
        guard listening, !finishing else { return }
        let now = Date()
        if transcript.isEmpty {
            if now.timeIntervalSince(startedAt) > 6 { finish() }          // nothing said at all
            return
        }
        let quietVoice = now.timeIntervalSince(lastLoud) > 1.1
        let quietText = now.timeIntervalSince(lastPartial)
        // Done when the voice has stopped and the text has settled, or the text hasn't changed for long
        if (quietVoice && quietText > 0.7) || quietText > 2.2 { finish() }
    }

    private func closeMicrophone() {
        direct?.stop(); direct = nil
        if let e = engine {
            if e.isRunning { e.stop() }
            e.inputNode.removeTap(onBus: 0)
            engine = nil
        }
    }

    private func cleanup() {
        silenceTimer?.invalidate(); maxTimer?.invalidate()
        spotify.duck(false)
        closeMicrophone()
        request?.endAudio()
        task?.cancel()
        request = nil; task = nil
        listening = false
        shown = [Float](repeating: 0, count: Spectrum.bands)
        hub.send(shown)
    }

    func finish() {
        guard listening else { return }
        if !finishing, task != nil, !transcript.isEmpty {
            // Close the mic and give the recognizer a moment for its final, more accurate text
            finishing = true
            closeMicrophone()
            request?.endAudio()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.finish() }
            return
        }
        let phrase = transcript
        cleanup()
        if phrase.isEmpty, !choices.isEmpty { choose(0); return }         // no answer: the first one
        guard !phrase.isEmpty else { Self.sound("Funk"); show(tr("Ничего не услышал")); return }
        Self.sound("Pop")                                    // heard you
        self.phrase = phrase
        if !choices.isEmpty, answered(phrase) { return }
        let brain = ClaudeBrain.shared
        guard brain.isOn else { runLocal(phrase); return }
        // "Нет, это другой трек" is clear without the AI
        if VoiceCommand.parse(phrase, last: recent) == .wrong { run(.wrong); return }
        show(tr("Думаю…"), keep: true)
        let playing = spotify.title.isEmpty ? "" : "\(spotify.title) — \(spotify.artist)"
        brain.interpret(phrase, nowPlaying: playing, earlier: earlier) { [weak self] answer, error in
            guard let self = self else { return }
            guard let a = answer else {
                // Claude unreachable or misconfigured: the local parser still works
                self.runLocal(phrase, note: error)
                return
            }
            if let cmd = a.command { self.run(cmd, reply: a.reply) }
            else { self.remember("answered: \(a.reply)"); self.show(a.reply.isEmpty ? tr("Не понял: %@", "\(phrase)") : a.reply, seconds: 6) }
        }
    }

    /// What was played last by voice, unless it was long ago
    private var recent: VoiceCommand.Last? { last.flatMap { Date().timeIntervalSince($0.at) < Self.memoryAge ? $0.what : nil } }

    private func runLocal(_ phrase: String, note: String? = nil) {
        guard let cmd = VoiceCommand.parse(phrase, last: recent) else {
            remember("not understood")
            Self.sound("Funk"); show(note.map { "Claude: \($0)" } ?? tr("Не понял: %@", "\(phrase)")); return
        }
        run(cmd)
    }

    private func run(_ cmd: VoiceCommand, reply: String? = nil) {
        switch cmd {
        case .pause: if spotify.playing { spotify.playPause() }; remember("paused"); show(reply ?? tr("Пауза"))
        case .resume: if !spotify.playing { spotify.playPause() }; remember("resumed"); show(reply ?? tr("Играю"))
        case .next: spotify.next(); remember("next track"); show(reply ?? tr("Следующий трек"))
        case .previous: spotify.previous(); remember("previous track"); show(reply ?? tr("Предыдущий трек"))
        case .like: spotify.like(); remember("liked \(spotify.title)"); show(reply ?? tr("Лайк"))
        case .another(let scope):
            // After a joint song: another joint song of the same two
            if scope != .album, let l = recent, SpotifyAPI.pair(l.query) != nil {
                run(.play(.track, l.query, mine: false, own: false), reply: reply); return
            }
            let api = SpotifyAPI.shared
            guard !api.clientID.isEmpty, api.isLoggedIn else {
                show(tr("Войдите в Spotify: Настройки → Голос")); return
            }
            guard spotify.currentURI.hasPrefix("spotify:track:") else {
                Self.sound("Funk"); show(spotify.hasTrack ? tr("Это пока работает только со Spotify") : tr("Сначала включите какой-нибудь трек")); return
            }
            show(scope == .album ? tr("Ищу другой трек из альбома…") : tr("Ищу другой трек…"), keep: true)
            api.another(than: spotify.currentURI, scope: scope) { [weak self] uri, name in
                guard let self = self else { return }
                guard let uri = uri else { Self.sound("Funk"); self.show(tr("Не нашёл другого трека")); return }
                self.spotify.play(uri: uri)
                self.remember("played another track: \(name ?? "")")
                self.show(tr("Включаю ") + (name ?? tr("другой трек")), seconds: 4)
            }
        case .wrong:
            guard let a = asked, let l = last, Date().timeIntervalSince(l.at) < Self.memoryAge else {
                run(.another(.any), reply: reply); return
            }
            play(a.kind, a.query, mine: a.mine, own: a.own, except: a.tried, reply: reply)
        case .play(let kind, let q, let mine, let own):
            // The same words again while the answer to them is playing: it was not the right one
            if let a = asked, let l = last, a.kind == kind, SpotifyAPI.norm(a.query) == SpotifyAPI.norm(q), kind == .track,
               Date().timeIntervalSince(l.at) < 180, a.tried.last == spotify.currentURI {
                play(kind, q, mine: mine, own: own, except: a.tried, reply: reply)
            } else {
                play(kind, q, mine: mine, own: own, except: [], reply: reply)
            }
        }
    }

    // MARK: "Which one?"

    private func ask(_ options: [SpotifyAPI.Option], _ q: String, except: [String]) {
        choices = options
        choosing = (q, except)
        remember("asked which one: " + options.map { "\($0.title) — \($0.artist)" }.joined(separator: " / "))
        show(tr("Какую включить?"), keep: true)
        waitForChoice()
        start()                                              // the answer can be said at once
    }

    /// Without an answer the first one plays: a missed question should not leave the request undone
    private func waitForChoice() {
        choiceTimer?.invalidate()
        choiceTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            guard let self = self, !self.choices.isEmpty else { return }
            if self.listening { self.waitForChoice() } else { self.choose(0) }
        }
    }

    private func endChoice() {
        choiceTimer?.invalidate(); choiceTimer = nil
        choices = []; choosing = nil
    }

    /// Also called by a click on the island
    func choose(_ i: Int) {
        guard choices.indices.contains(i), let c = choosing else { return }
        if listening { cleanup() }
        let o = choices[i]
        endChoice()
        started(.track, c.query, uri: o.uri, name: "\(o.title) — \(o.artist)", mine: false, own: false, except: c.except, reply: nil)
    }

    /// Whether the phrase was the answer to the question; a new command is not
    private func answered(_ phrase: String) -> Bool {
        guard let c = choosing else { return false }
        switch SpotifyAPI.pick(phrase, choices) {
        case .option(let i): choose(i); return true
        case .cancel: endChoice(); remember("cancelled"); show(tr("Хорошо, не включаю")); return true
        case .unknown: break
        }
        endChoice()
        let t = " " + SpotifyAPI.norm(phrase) + " "
        if [" включи ", " поставь ", " вруби ", " запусти ", " play ", " put on "].contains(where: t.hasPrefix) { return false }
        // Somebody who is not on the list: "Бинг Кросби"
        play(.track, c.query + " " + SpotifyAPI.norm(phrase), mine: false, own: false, except: c.except, reply: nil, asks: false)
        return true
    }

    private func play(_ kind: SpotifyAPI.Kind, _ q: String, mine: Bool, own: Bool, except: [String], reply: String?, asks: Bool = true) {
        endChoice()
        let api = SpotifyAPI.shared
        guard !api.clientID.isEmpty, api.isLoggedIn else {
            show(tr("Войдите в Spotify: Настройки → Голос")); return
        }
        show(tr("Ищу: %@…", "\(q)"), keep: true)
        let ask = { [weak self] (o: [SpotifyAPI.Option]) in self?.ask(o, q, except: except) ?? () }
        api.find(kind, q, mine: mine, own: own, except: except, ask: asks && SpotifyAPI.asks ? ask : nil) { [weak self] uri, name in
            guard let self = self else { return }
            guard let uri = uri else {
                self.remember("found nothing for \(kind.rawValue) \"\(q)\"")
                Self.sound("Funk"); self.show(except.isEmpty ? tr("Не нашёл: %@", "\(q)") : tr("Других вариантов не нашёл")); return
            }
            self.started(kind, q, uri: uri, name: name, mine: mine, own: own, except: except, reply: reply)
        }
    }

    private func started(_ kind: SpotifyAPI.Kind, _ q: String, uri: String, name: String?, mine: Bool, own: Bool, except: [String], reply: String?) {
        spotify.play(uri: uri)
        asked = (kind, q, mine, own, except + [uri])
        // A bare name may have turned out to be an artist or an own playlist
        let found = uri.split(separator: ":").dropFirst().first.flatMap { SpotifyAPI.Kind(rawValue: String($0)) } ?? kind
        last = (Date(), VoiceCommand.Last(query: q, kind: found))
        remember("played \(found.rawValue) \"\(name ?? q)\"")
        let what: String
        switch found {
        case .album: what = tr("альбом")
        case .playlist: what = tr("плейлист")
        case .artist: what = tr("артиста")
        case .track, .liked: what = ""
        }
        if let r = reply, !r.isEmpty, let n = name {
            show(r + " · " + n, seconds: 5)
        } else {
            show((tr("Включаю ") + what + " " + (name ?? q)).replacingOccurrences(of: "  ", with: " "))
        }
    }

    /// Short system sounds as feedback (quiet, no files shipped)
    static func sound(_ name: String) {
        guard let s = NSSound(named: NSSound.Name(name)) else { return }
        s.volume = 0.6
        s.play()
    }

    private func show(_ text: String, keep: Bool = false, seconds: TimeInterval = 3) {
        status = text
        statusTimer?.invalidate()
        guard !keep else { return }
        statusTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.status = "" }
    }
}
