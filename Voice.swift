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
        SecItemDelete(q as CFDictionary)
        guard let v = value, let d = v.data(using: .utf8) else { return }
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
    var isLoggedIn: Bool { Keychain.get("refresh") != nil }
    var onChange: (() -> Void)?
    private(set) var lastError: String?

    private var accessToken: String?
    private var accessExpiry = Date.distantPast
    private var verifier = ""
    private var state = ""
    private var listener: NWListener?

    func logout() {
        Keychain.set("refresh", nil)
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
                    if (json?["error"] as? String) == "invalid_grant" { Keychain.set("refresh", nil) }
                    self.onChange?()
                    done(nil); return
                }
                self.accessToken = access
                self.accessExpiry = Date().addingTimeInterval(Double(json?["expires_in"] as? Int ?? 3600) - 60)
                if let r = json?["refresh_token"] as? String { Keychain.set("refresh", r) }
                self.lastError = nil
                self.onChange?()
                done(access)
            }
        }.resume()
    }

    private func withToken(_ done: @escaping (String?) -> Void) {
        if let t = accessToken, Date() < accessExpiry { done(t); return }
        guard let refresh = Keychain.get("refresh"), !clientID.isEmpty else { done(nil); return }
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

    enum Kind: String { case track, album, playlist, artist }

    /// URI and display name of the best match. Playlists: the user's own first, then public ones.
    func find(_ kind: Kind, _ query: String, done: @escaping (_ uri: String?, _ name: String?) -> Void) {
        let search = {
            self.get("/search", [URLQueryItem(name: "q", value: query), URLQueryItem(name: "type", value: kind.rawValue),
                                 URLQueryItem(name: "limit", value: "5")]) { json in
                let items = ((json?[kind.rawValue + "s"] as? [String: Any])?["items"] as? [Any])?
                    .compactMap { $0 as? [String: Any] } ?? []
                guard let best = items.first, let uri = best["uri"] as? String else { done(nil, nil); return }
                var name = best["name"] as? String ?? query
                if let artists = best["artists"] as? [[String: Any]], let a = artists.first?["name"] as? String {
                    name += " — " + a
                }
                done(uri, name)
            }
        }
        guard kind == .playlist else { search(); return }
        get("/me/playlists", [URLQueryItem(name: "limit", value: "50")]) { json in
            let mine = (json?["items"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
            let q = query.lowercased()
            if let p = mine.first(where: { ($0["name"] as? String)?.lowercased().contains(q) == true }),
               let uri = p["uri"] as? String {
                done(uri, p["name"] as? String)
            } else {
                search()
            }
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
    case play(SpotifyAPI.Kind, String)

    /// Understands Russian and English phrases
    static func parse(_ phrase: String) -> VoiceCommand? {
        var t = " " + phrase.lowercased().replacingOccurrences(of: "ё", with: "е")
            .components(separatedBy: CharacterSet.punctuationCharacters).joined() + " "
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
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
        var kind = SpotifyAPI.Kind.track
        let kinds: [(SpotifyAPI.Kind, [String])] = [
            (.album, [" альбом ", " album "]),
            (.playlist, [" плейлист ", " playlist ", " подборку "]),
            (.artist, [" артиста ", " артист ", " исполнителя ", " группу ", " artist ", " band "]),
            (.track, [" песню ", " трек ", " композицию ", " song ", " track "]),
        ]
        outer: for (k, words) in kinds {
            for w in words where t.contains(w) {
                kind = k
                t = t.replacingOccurrences(of: w, with: " ")
                break outer
            }
        }
        let q = t.split(separator: " ").joined(separator: " ")
        return q.isEmpty ? nil : .play(kind, q)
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
        guard !phrase.isEmpty else { show("Ничего не услышал"); return }
        guard let cmd = VoiceCommand.parse(phrase) else { show("Не понял: \(phrase)"); return }
        run(cmd)
    }

    private func run(_ cmd: VoiceCommand) {
        switch cmd {
        case .pause: if spotify.playing { spotify.playPause() }; show("Пауза")
        case .resume: if !spotify.playing { spotify.playPause() }; show("Играю")
        case .next: spotify.next(); show("Следующий трек")
        case .previous: spotify.previous(); show("Предыдущий трек")
        case .like: spotify.like(); show("Лайк")
        case .play(let kind, let q):
            let api = SpotifyAPI.shared
            guard !api.clientID.isEmpty, api.isLoggedIn else {
                show("Войдите в Spotify: Настройки → Голос"); return
            }
            show("Ищу: \(q)…", keep: true)
            api.find(kind, q) { [weak self] uri, name in
                guard let self = self else { return }
                guard let uri = uri else { self.show("Не нашёл: \(q)"); return }
                self.spotify.play(uri: uri)
                let what: String
                switch kind {
                case .album: what = "альбом"
                case .playlist: what = "плейлист"
                case .artist: what = "артиста"
                case .track: what = ""
                }
                self.show(("Включаю " + what + " " + (name ?? q)).replacingOccurrences(of: "  ", with: " "))
            }
        }
    }

    private func show(_ text: String, keep: Bool = false) {
        status = text
        statusTimer?.invalidate()
        guard !keep else { return }
        statusTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in self?.status = "" }
    }
}
