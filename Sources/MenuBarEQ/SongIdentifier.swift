// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
import Foundation
import AVFoundation
import Accelerate
import ShazamKit
import MusicKit
import SwiftUI

// "Identify song": on request, Barbeat listens to what it already hears (the tap's samples, nothing new is captured)
// for up to 20 seconds and asks Shazam what's playing. ShazamKit turns the sound into a fingerprint on the Mac;
// only that fingerprint goes to Apple, never the audio. It stops at the first match.

/// What a song lookup found.
struct SongInfo: Equatable {
    var title: String
    var artist: String?
    var album: String?
    var genres: [String]
    var artworkURL: URL?
    var appleMusicURL: URL?
    var webURL: URL?
    var isrc: String?
    var shazamID: String?
    var explicit: Bool
    /// Where in the song the heard audio was, and when that was.
    var matchOffset: TimeInterval
    var matchedAt: Date
    /// From pressing the button to the answer.
    var secondsToMatch: TimeInterval
    /// Seconds of sound handed to ShazamKit by then.
    var secondsHeard: Double
    /// From the Apple Music catalog, when Shazam links the match to it.
    var videoURL: URL? = nil
    var releaseDate: Date? = nil
    var duration: TimeInterval? = nil
    var composer: String? = nil

    /// Where the song is now (if it kept playing).
    var position: TimeInterval { matchOffset + Date().timeIntervalSince(matchedAt) }
}

final class SongIdentifier: NSObject, ObservableObject {
    static let shared = SongIdentifier()

    enum State: Equatable {
        case idle
        case listening(since: Date)
        case found(SongInfo)
        case notFound(silent: Bool)
        case failed(String)
    }

    /// Only changed on the main thread.
    @Published private(set) var state: State = .idle

    /// Where to listen: the tap's sample store and its sample rate, or nil while Barbeat isn't listening.
    /// Set by OverlayController; called on the main thread.
    var audio: (() -> (ring: SampleRingBuffer, sampleRate: Double)?)?

    /// Gives up after this long without a match.
    static let timeout: TimeInterval = 20

    // Everything below is only touched on `queue`.
    private let queue = DispatchQueue(label: "com.ia.barbeat.song-id", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var session: SHSession?
    /// The local test catalog, if there is one.
    private var catalog: SHCustomCatalog?
    private var ring: SampleRingBuffer?
    private var format: AVAudioFormat?
    private var cursor: UInt64 = 0
    private static let chunkCapacity = 1 << 16
    private let mono = UnsafeMutablePointer<Float>.allocate(capacity: chunkCapacity)
    private var started = Date()
    private var heard: Double = 0
    private var loudest: Float = 0
    private var misses = 0

    private let verbose: Bool
    /// `--identify-catalog file.shazamcatalog` matches against a local catalog instead of Shazam's, to test the
    /// listening side without the network (or before ShazamKit is set up for the app ID).
    private let catalogURL: URL?

    override init() {
        let args = CommandLine.arguments
        verbose = args.contains("--verbose") || args.contains("--identify")
        catalogURL = args.firstIndex(of: "--identify-catalog").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
        super.init()
    }

    var isListening: Bool { if case .listening = state { return true } else { return false } }

    /// Starts listening (main thread). Pressing it again while listening does nothing.
    func identify() {
        guard !isListening else { return }
        guard let source = audio?(), source.sampleRate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: source.sampleRate, channels: 1) else {
            state = .failed("Barbeat isn't listening to anything right now.")
            log("not listening, nothing to identify")
            return
        }
        let session: SHSession
        var customCatalog: SHCustomCatalog?
        if let catalogURL {
            let catalog = SHCustomCatalog()
            do {
                try catalog.add(from: catalogURL)
            } catch {
                state = .failed("Couldn't open the test catalog.")
                log("can't read catalog \(catalogURL.path): \(error)")
                return
            }
            session = SHSession(catalog: catalog)
            customCatalog = catalog
        } else {
            session = SHSession()
        }
        session.delegate = self
        let now = Date()
        state = .listening(since: now)
        log(String(format: "listening at %.0f Hz (%@)", source.sampleRate, catalogURL == nil ? "Shazam catalog" : "local catalog \(catalogURL!.lastPathComponent)"))
        queue.async { [self] in
            stopFeeding()
            self.session = session
            catalog = customCatalog
            self.ring = source.ring
            self.format = format
            // Cursor 0: starts with whatever the ring still holds (its last ~0.7 s), then everything new.
            cursor = 0
            started = now
            heard = 0
            loudest = 0
            misses = 0
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(20))
            timer.setEventHandler { [weak self] in self?.feed() }
            self.timer = timer
            timer.resume()
        }
    }

    /// The sound's sample rate turned out to be different (main thread): a lookup under way starts its fingerprint
    /// over with the right one, since a fingerprint made at the wrong rate can't match (or matches the wrong song).
    func rateChanged() {
        guard isListening, let source = audio?(), source.sampleRate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: source.sampleRate, channels: 1) else { return }
        queue.async { [self] in
            guard let old = session, self.format?.sampleRate != source.sampleRate else { return }
            log(String(format: "now at %.0f Hz, starting the fingerprint over", source.sampleRate))
            let fresh = catalog.map { SHSession(catalog: $0) } ?? SHSession()
            old.delegate = nil
            fresh.delegate = self
            session = fresh
            self.format = format
            // The full time again, from here.
            started = Date()
            heard = 0
        }
    }

    /// For `--song-snapshot`: shows a made-up state, to draw the song page without asking Shazam.
    func pretend(_ state: State) {
        self.state = state
    }

    /// Stops listening without an answer (main thread).
    func cancel() {
        guard isListening else { return }
        state = .idle
        log("cancelled")
        queue.async { [self] in stopFeeding() }
    }

    // MARK: - On `queue`

    private func feed() {
        guard let ring, let format, let session else { return }
        let (count, _) = ring.readNew(since: &cursor, into: mono, limit: Self.chunkCapacity)
        if count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
           let channel = buffer.floatChannelData?[0] {
            channel.update(from: mono, count: count)
            buffer.frameLength = AVAudioFrameCount(count)
            var peak: Float = 0
            vDSP_maxmgv(mono, 1, &peak, vDSP_Length(count))
            loudest = max(loudest, peak)
            heard += Double(count) / format.sampleRate
            session.matchStreamingBuffer(buffer, at: nil)
        }
        if Date().timeIntervalSince(started) >= Self.timeout {
            let silent = loudest < 0.001
            log(String(format: "no match after %.0f s (heard %.1f s of sound, %d tries%@)",
                       Self.timeout, heard, misses, silent ? ", all silent" : ""))
            finish(.notFound(silent: silent))
        }
    }

    private func finish(_ result: State) {
        stopFeeding()
        DispatchQueue.main.async { [self] in
            // A cancel may have come in meanwhile.
            guard isListening else { return }
            state = result
        }
    }

    private func stopFeeding() {
        timer?.cancel()
        timer = nil
        session?.delegate = nil
        session = nil
        ring = nil
    }

    private func found(_ match: SHMatch) {
        guard let item = match.mediaItems.first else { return }
        let song = item.songs.first
        let info = SongInfo(
            title: item.title ?? song?.title ?? "Unknown song",
            artist: item.artist ?? song?.artistName,
            album: song?.albumTitle,
            genres: item.genres.isEmpty ? (song?.genreNames ?? []) : item.genres,
            artworkURL: item.artworkURL ?? song?.artwork?.url(width: 600, height: 600),
            appleMusicURL: item.appleMusicURL ?? song?.url,
            webURL: item.webURL,
            isrc: item.isrc ?? song?.isrc,
            shazamID: item.shazamID,
            explicit: item.explicitContent,
            matchOffset: item.predictedCurrentMatchOffset,
            matchedAt: Date(),
            secondsToMatch: Date().timeIntervalSince(started),
            secondsHeard: heard,
            videoURL: item.videoURL,
            releaseDate: song?.releaseDate,
            duration: song?.duration,
            composer: song?.composerName)
        if verbose {
            log(String(format: "MATCH in %.1f s (heard %.1f s, %d misses before): %@ · %@",
                       info.secondsToMatch, info.secondsHeard, misses, info.title, info.artist ?? "-"))
            log("  album: \(info.album ?? "-") · genres: \(info.genres.isEmpty ? "-" : info.genres.joined(separator: ", "))"
                + " · explicit: \(info.explicit ? "yes" : "no") · items: \(match.mediaItems.count)")
            log(String(format: "  offset in song: %.1f s (heard at %.1f s) · frequency skew %.4f",
                       item.predictedCurrentMatchOffset, item.matchOffset, item.frequencySkew))
            log("  ISRC: \(info.isrc ?? "-") · Shazam ID: \(info.shazamID ?? "-") · Apple Music ID: \(item.appleMusicID ?? "-")")
            log("  artwork: \(info.artworkURL?.absoluteString ?? "-")")
            log("  Apple Music: \(info.appleMusicURL?.absoluteString ?? "-")")
            log("  web: \(info.webURL?.absoluteString ?? "-") · video: \(item.videoURL?.absoluteString ?? "-")")
            if let song {
                log("  MusicKit song: \(song.title) · \(song.albumTitle ?? "-") · released \(song.releaseDate.map { "\($0)" } ?? "-")"
                    + " · \(song.duration.map { String(format: "%.0f s", $0) } ?? "-") · composer \(song.composerName ?? "-")")
            } else {
                log("  MusicKit song: none")
            }
        }
        finish(.found(info))
    }

    private func missed(_ signature: SHSignature, error: Error?) {
        guard let error else {
            misses += 1
            log(String(format: "no match yet (%.1f s fingerprint, %.1f s in)", signature.duration, Date().timeIntervalSince(started)))
            return
        }
        let ns = error as NSError
        log("failed: \(ns.domain) \(ns.code): \(ns.userInfo[NSDebugDescriptionErrorKey] as? String ?? ns.localizedDescription)")
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            log("  underlying: \(underlying.domain) \(underlying.code) HTTP \(underlying.userInfo["AMSHTTPStatusCode"] ?? "-")")
        }
        let message = Self.describe(ns)
        log("  shown as: \(message)")
        finish(.failed(message))
    }

    private static func describe(_ error: NSError) -> String {
        let debug = error.userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        // Shazam's server turns the app away (HTTP 401) until ShazamKit is switched on for its App ID. Apps get
        // "Missing entitlements", command-line tools "Please check that you have enabled the ShazamKit App Service".
        if debug.contains("App Service") || debug.localizedCaseInsensitiveContains("entitlement")
            || underlying?.userInfo["AMSHTTPStatusCode"] as? Int == 401 {
            return "Song lookup isn't set up for this copy of Barbeat yet."
        }
        if error.domain == NSURLErrorDomain || underlying?.domain == NSURLErrorDomain {
            return "Couldn't reach Shazam. Check your internet connection."
        }
        return "Couldn't look up the song (\(error.domain) \(error.code))."
    }

    private func log(_ text: String) {
        if verbose { print("song: \(text)") }
    }
}

extension SongIdentifier: SHSessionDelegate {
    func session(_ session: SHSession, didFind match: SHMatch) {
        queue.async { [self] in
            guard session === self.session else { return }
            found(match)
        }
    }

    func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) {
        queue.async { [self] in
            guard session === self.session else { return }
            missed(signature, error: error)
        }
    }
}

// MARK: - The panel row

struct SongRow: View {
    @ObservedObject var identifier: SongIdentifier
    @ObservedObject private var page = SongPage.shared

    var body: some View {
        HStack(spacing: 10) {
            artwork
            VStack(alignment: .leading, spacing: 2) {
                switch identifier.state {
                case .idle:
                    Text("Identify Song").font(.callout)
                    caption("Asks Shazam what's playing")
                case .listening(let since):
                    Text("Listening…").font(.callout)
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        caption("\(Int(context.date.timeIntervalSince(since))) s of up to \(Int(SongIdentifier.timeout)) s")
                    }
                case .found(let song):
                    Text(song.title).font(.callout.weight(.semibold)).lineLimit(1)
                    caption([song.artist, song.album].compactMap { $0 }.joined(separator: " · "))
                case .notFound(let silent):
                    Text("No match").font(.callout)
                    caption(silent ? "Nothing was playing." : "Shazam didn't recognize it.")
                case .failed(let message):
                    Text("Couldn't identify").font(.callout)
                    caption(message)
                }
            }
            Spacer(minLength: 4)
            if case .found = identifier.state {
                Button { SongPage.shared.show() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(.borderless)
                    .help("Show the song page again")
            }
            if page.isShowing && page.staysUp {
                Button("Stop") { page.close() }
                    .controlSize(.small)
                    .help("Closes Now Playing")
            } else if identifier.isListening {
                Button("Cancel") { identifier.cancel() }
                    .controlSize(.small)
            } else {
                Button { page.startNowPlaying() } label: { Image(systemName: "pin") }
                    .buttonStyle(.borderless)
                    .help("Now Playing: a full-screen song page that stays up and follows each new song, like a visualizer")
                Button(identifier.state == .idle ? "Identify" : "Again") { SongPage.shared.identify() }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .help("Listens for up to 20 seconds and asks Shazam what's playing. Only a fingerprint of the sound is sent, never the sound itself.")
    }

    @ViewBuilder private var artwork: some View {
        if case .found(let song) = identifier.state, let url = song.artworkURL {
            AsyncImage(url: url) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Color.primary.opacity(0.1)
            }
            .frame(width: 32, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 4))
        } else if identifier.isListening {
            ProgressView().controlSize(.small).frame(width: 20)
        } else {
            Image(systemName: "music.note")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 20)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}
