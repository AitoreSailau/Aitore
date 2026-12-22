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
// The microphone is on only between a press of the mic button and the end of the phrase.

// MARK: Keychain

enum Keychain {
    private static let service = "sabina.spotify"

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ account: String, _ value: String?) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        guard let v = value, let d = v.data(using: .utf8) else { SecItemDelete(q as CFDictionary); return }
        if SecItemUpdate(q as CFDictionary, [kSecValueData as String: d] as CFDictionary) == errSecSuccess { return }
        var add = q
        add[kSecValueData as String] = d
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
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
        refreshToken = nil
        accessToken = nil
        onChange?()
    }

    // Login: browser → Spotify → http://127.0.0.1:43821/callback?code=… → token exchange
    func login() {
        guard !clientID.isEmpty else { lastError = "сначала вставьте Client ID"; onChange?(); return }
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
            URLQueryItem(name: "scope", value: "playlist-read-private playlist-read-collaborative"),
        ]
        guard startListener() else { lastError = "порт \(Self.port) занят"; onChange?(); return }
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
                let body = ok ? "Sabina: вход в Spotify выполнен. Окно можно закрыть."
                              : "Sabina: не удалось войти в Spotify. Попробуйте ещё раз из настроек."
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
            lastError = items.first(where: { $0.name == "error" })?.value ?? "вход отменён"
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
                    self.lastError = (json?["error_description"] as? String) ?? (json?["error"] as? String) ?? "нет связи со Spotify"
                    if (json?["error"] as? String) == "invalid_grant" { self.refreshToken = nil }
                    self.onChange?()
                    done(nil); return
                }
                self.accessToken = access
                self.accessExpiry = Date().addingTimeInterval(Double(json?["expires_in"] as? Int ?? 3600) - 60)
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

    enum Kind: String { case track, album, playlist, artist, liked }

    private var userID: String?
    private var myPlaylists: [(name: String, uri: String)]?
    private var myPlaylistsAt = Date.distantPast

    static func norm(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The user's playlists (up to 200), cached for 10 minutes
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
    func find(_ kind: Kind, _ query: String, mine: Bool = false, own: Bool = false, done: @escaping (_ uri: String?, _ name: String?) -> Void) {
        if kind == .liked {
            let play = { (id: String) in done("spotify:user:\(id):collection", "Любимые треки") }
            if let id = userID { play(id); return }
            get("/me", []) { json in
                guard let id = json?["id"] as? String else { done(nil, nil); return }
                self.userID = id
                play(id)
            }
            return
        }
        let search = {
            let type = kind == .liked ? "track" : kind.rawValue
            self.get("/search", [URLQueryItem(name: "q", value: query), URLQueryItem(name: "type", value: type),
                                 URLQueryItem(name: "limit", value: "5")]) { json in
                let items = ((json?[type + "s"] as? [String: Any])?["items"] as? [Any])?
                    .compactMap { $0 as? [String: Any] } ?? []
                guard let best = items.first, let uri = best["uri"] as? String else { done(nil, nil); return }
                var name = best["name"] as? String ?? query
                if let artists = best["artists"] as? [[String: Any]], let a = artists.first?["name"] as? String {
                    name += " — " + a
                }
                done(uri, name)
            }
        }
        // Playlists, "my …" and phrases without a kind: the user's own playlists win
        guard kind == .playlist || own else { search(); return }
        loadMyPlaylists { list in
            if let p = self.matchMine(query, in: list) { done(p.uri, p.name) }
            else if mine && kind == .track {
                // "my X" that is not a playlist name: search it as a playlist after all
                self.find(.playlist, query, done: done)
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
    /// mine: said "мой/my"; own: check the user's playlists first (no explicit kind was said)
    case play(SpotifyAPI.Kind, String, mine: Bool, own: Bool)

    /// Understands Russian and English phrases
    static func parse(_ phrase: String) -> VoiceCommand? {
        var t = " " + phrase.lowercased().replacingOccurrences(of: "ё", with: "е")
            .components(separatedBy: CharacterSet.punctuationCharacters).joined() + " "
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        // The user's liked songs
        if has([" любимые трек", " любимые песн", " любимую музык", " мои лайк", " лайкнут", " понравивш", " избранн",
                " liked songs", " my likes", " favorite songs", " favourite songs", " favorite tracks", " favourite tracks"]) {
            return .play(.liked, "liked", mine: true, own: true)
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
        let q = t.split(separator: " ").joined(separator: " ")
        // No "песню/альбом/…": a name of one of the user's playlists wins over a song search
        return q.isEmpty ? nil : .play(kind, q, mine: mine, own: mine || !explicitKind)
    }
}

// MARK: Speech

final class VoiceAssistant: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var transcript = ""
    @Published private(set) var status = ""      // shown in the island for a moment after a command

    private let spotify: Spotify
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTimer: Timer?
    private var maxTimer: Timer?
    private var statusTimer: Timer?

    init(spotify: Spotify) { self.spotify = spotify }

    func toggle() { listening ? finish() : start() }

    func start() {
        guard !listening else { return }
        SFSpeechRecognizer.requestAuthorization { auth in
            DispatchQueue.main.async {
                guard auth == .authorized else { self.show("Нет доступа к распознаванию речи"); return }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async { ok ? self.begin() : self.show("Нет доступа к микрофону") }
                }
            }
        }
    }

    private func begin() {
        let lang = Locale.preferredLanguages.first?.hasPrefix("en") == true ? "en-US" : "ru-RU"
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: lang)), rec.isAvailable else {
            show("Распознавание речи недоступно"); return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }   // audio stays on the Mac
        request = req
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak req] buf, _ in
            req?.append(buf)
        }
        engine.prepare()
        do { try engine.start() } catch { show("Микрофон не запускается"); cleanup(); return }
        transcript = ""
        status = ""
        listening = true
        Self.sound("Tink")                                   // started listening
        task = rec.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self, self.listening else { return }
                if let r = result {
                    self.transcript = r.bestTranscription.formattedString
                    self.armSilence(r.isFinal ? 0.1 : 1.4)
                }
                if error != nil && result == nil { self.finish() }
            }
        }
        armSilence(5)                                        // nothing said at all
        maxTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in self?.finish() }
    }

    private func armSilence(_ s: TimeInterval) {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: s, repeats: false) { [weak self] _ in self?.finish() }
    }

    private func cleanup() {
        silenceTimer?.invalidate(); maxTimer?.invalidate()
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil; task = nil
        listening = false
    }

    func finish() {
        guard listening else { return }
        let phrase = transcript
        cleanup()
        guard !phrase.isEmpty else { Self.sound("Funk"); show("Ничего не услышал"); return }
        guard let cmd = VoiceCommand.parse(phrase) else { Self.sound("Funk"); show("Не понял: \(phrase)"); return }
        Self.sound("Pop")                                    // heard you
        run(cmd)
    }

    private func run(_ cmd: VoiceCommand) {
        switch cmd {
        case .pause: if spotify.playing { spotify.playPause() }; show("Пауза")
        case .resume: if !spotify.playing { spotify.playPause() }; show("Играю")
        case .next: spotify.next(); show("Следующий трек")
        case .previous: spotify.previous(); show("Предыдущий трек")
        case .like: spotify.like(); show("Лайк")
        case .play(let kind, let q, let mine, let own):
            let api = SpotifyAPI.shared
            guard !api.clientID.isEmpty, api.isLoggedIn else {
                show("Войдите в Spotify: Настройки → Голос"); return
            }
            show("Ищу: \(q)…", keep: true)
            api.find(kind, q, mine: mine, own: own) { [weak self] uri, name in
                guard let self = self else { return }
                guard let uri = uri else { Self.sound("Funk"); self.show("Не нашёл: \(q)"); return }
                self.spotify.play(uri: uri)
                let what: String
                switch kind {
                case .album: what = "альбом"
                case .playlist: what = "плейлист"
                case .artist: what = "артиста"
                case .track, .liked: what = ""
                }
                self.show(("Включаю " + what + " " + (name ?? q)).replacingOccurrences(of: "  ", with: " "))
            }
        }
    }

    /// Short system sounds as feedback (quiet, no files shipped)
    static func sound(_ name: String) {
        guard let s = NSSound(named: NSSound.Name(name)) else { return }
        s.volume = 0.6
        s.play()
    }

    private func show(_ text: String, keep: Bool = false) {
        status = text
        statusTimer?.invalidate()
        guard !keep else { return }
        statusTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in self?.status = "" }
    }
}
