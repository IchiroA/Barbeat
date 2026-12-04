// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
#if !APP_STORE
import Foundation

// Lyrics on the song page (GitHub build only). Pressing Lyrics asks LRCLIB (lrclib.net), a free, community-run lyrics
// library, for the found song's lyrics, time-stamped when it has them, so the page can follow along with the song.
// Only the song's title, artist, album and length are sent, and only when Lyrics is pressed.
// Not in the App Store build: LRCLIB doesn't license the lyrics it shares from their publishers.

struct SongLyrics: Equatable {
    struct Line: Equatable {
        /// Seconds into the song.
        let time: TimeInterval
        let text: String
    }

    /// Time-stamped lines in order (empty when only plain lyrics exist).
    var synced: [Line]
    /// The lyrics as plain lines.
    var plain: [String]
    var instrumental: Bool

    var isSynced: Bool { !synced.isEmpty }

    /// The synced line being sung `position` seconds into the song (nil before the first line).
    /// Lines light a fifth of a second early, so they're up as the words start.
    func lineIndex(at position: TimeInterval) -> Int? {
        let t = position + 0.2
        var lo = 0, hi = synced.count - 1
        var found: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if synced[mid].time <= t {
                found = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return found
    }

    /// LRC text: "[mm:ss.xx] words" per line, several time tags allowed; other tags ("[ar:…]") are left out.
    static func parseLRC(_ text: String) -> [Line] {
        var lines: [Line] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var times: [TimeInterval] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let time = Self.seconds(tag) { times.append(time) }
                rest = rest[rest.index(after: close)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            for time in times { lines.append(Line(time: time, text: words)) }
        }
        return lines.sorted { $0.time < $1.time }
    }

    private static func seconds(_ tag: Substring) -> TimeInterval? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
        return minutes * 60 + seconds
    }
}

/// Looks up and keeps the lyrics of found songs (for as long as Barbeat runs; nothing is saved).
final class LyricsStore: ObservableObject {
    static let shared = LyricsStore()

    enum State: Equatable {
        case idle
        case loading
        case found(SongLyrics)
        /// LRCLIB has no lyrics for this song.
        case missing
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    /// The song `state` is about.
    private var songKey: String?
    /// Answers so far; nil means LRCLIB had none.
    private var cache: [String: SongLyrics?] = [:]
    private var task: URLSessionDataTask?
    private let verbose = CommandLine.arguments.contains("--verbose") || CommandLine.arguments.contains("--identify")

    private static func key(_ song: SongInfo) -> String {
        [song.title, song.artist ?? "", song.album ?? ""].joined(separator: "\u{1f}")
    }

    /// The state for `song` (idle if another song's lyrics are loaded).
    func state(for song: SongInfo) -> State {
        songKey == Self.key(song) ? state : .idle
    }

    /// Looks the song up, unless it's already loaded or loading (main thread).
    func load(_ song: SongInfo) {
        let key = Self.key(song)
        if songKey == key {
            switch state {
            case .loading, .found, .missing: return
            case .idle, .failed: break
            }
        }
        songKey = key
        task?.cancel()
        if let cached = cache[key] {
            state = cached.map { .found($0) } ?? .missing
            return
        }
        state = .loading
        // The exact lookup needs the album and length; without them, search.
        fetch(song, exact: song.album != nil && song.duration != nil, key: key)
    }

    private func fetch(_ song: SongInfo, exact: Bool, key: String) {
        var address = URLComponents(string: exact ? "https://lrclib.net/api/get" : "https://lrclib.net/api/search")!
        var query = [URLQueryItem(name: "track_name", value: song.title)]
        if let artist = song.artist { query.append(URLQueryItem(name: "artist_name", value: artist)) }
        if exact, let album = song.album, let duration = song.duration {
            query.append(URLQueryItem(name: "album_name", value: album))
            query.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
        }
        address.queryItems = query
        guard let url = address.url else { return finish(key, .failed("Couldn't look up the lyrics.")) }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Barbeat/\(Credits.version) (macOS; \(Credits.helpURL.absoluteString))", forHTTPHeaderField: "User-Agent")
        log("asking LRCLIB (\(exact ? "exact" : "search")) for \(song.title) · \(song.artist ?? "-")")
        task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error = error as NSError?, error.code == NSURLErrorCancelled { return }
            guard error == nil, let data else {
                self.log("LRCLIB unreachable: \(error?.localizedDescription ?? "no answer")")
                return self.finish(key, .failed("Couldn't reach LRCLIB. Check the internet connection and try again."))
            }
            if exact {
                if status == 200, let record = try? JSONDecoder().decode(Record.self, from: data), let lyrics = record.lyrics {
                    return self.finish(key, .found(lyrics))
                }
                // Not found exactly (other album, slightly different length): search instead.
                DispatchQueue.main.async {
                    guard self.songKey == key else { return }
                    self.fetch(song, exact: false, key: key)
                }
                return
            }
            guard status == 200, let records = try? JSONDecoder().decode([Record].self, from: data) else {
                self.log("LRCLIB search answered \(status)")
                return self.finish(key, status == 404 ? .missing : .failed("LRCLIB couldn't find the lyrics right now."))
            }
            // Prefer synced lyrics of about the right length, then any synced, then plain.
            let length = song.duration
            func near(_ r: Record) -> Bool { length.map { abs((r.duration ?? 0) - $0) <= 4 } ?? true }
            let best = records.first { $0.syncedLyrics?.isEmpty == false && near($0) }
                ?? records.first { $0.syncedLyrics?.isEmpty == false }
                ?? records.first { $0.plainLyrics?.isEmpty == false }
            self.finish(key, best?.lyrics.map { .found($0) } ?? .missing)
        }
        task?.resume()
    }

    private func finish(_ key: String, _ result: State) {
        DispatchQueue.main.async { [self] in
            guard songKey == key else { return }
            switch result {
            case .found(let lyrics):
                cache[key] = lyrics
                log("found \(lyrics.isSynced ? "\(lyrics.synced.count) synced lines" : "\(lyrics.plain.count) plain lines")\(lyrics.instrumental ? ", instrumental" : "")")
            case .missing:
                cache[key] = .some(nil)
                log("none on LRCLIB")
            default:
                break
            }
            state = result
        }
    }

    private func log(_ text: String) {
        if verbose { print("lyrics: \(text)") }
    }

    /// One song in LRCLIB's answer.
    private struct Record: Decodable {
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?

        var lyrics: SongLyrics? {
            let synced = syncedLyrics.map(SongLyrics.parseLRC) ?? []
            let plain = (plainLyrics ?? "").components(separatedBy: .newlines)
            let instrumental = self.instrumental ?? false
            guard !synced.isEmpty || plain.contains(where: { !$0.isEmpty }) || instrumental else { return nil }
            return SongLyrics(synced: synced, plain: plain, instrumental: instrumental)
        }
    }
}
#endif
