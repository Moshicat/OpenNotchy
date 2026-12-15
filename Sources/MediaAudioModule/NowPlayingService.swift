import AppKit
import Combine
import Foundation
import OpenNotchyCore

@MainActor
public final class NowPlayingService: ObservableObject {
    public typealias ScriptRunner = (String) async -> ShellResult
    @Published public private(set) var track: NowPlayingTrack?
    @Published public private(set) var visualizer = AudioVisualizerModel()
    @Published public private(set) var errorMessage: String?
    private weak var islandState: IslandState?
    private let runScript: ScriptRunner
    private var pollingTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var isRefreshing = false
    private var revision = 0
    private let artworkDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("OpenNotchy-Artwork-\(UUID().uuidString)", isDirectory: true)
    public static let liveActivityID = "media.now-playing"

    public init(islandState: IslandState? = nil,
                scriptRunner: @escaping ScriptRunner = { await ShellRunner.runAppleScript($0) }) {
        self.islandState = islandState
        self.runScript = scriptRunner
    }

    public func start() {
        guard pollingTask == nil else { return }
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            observers.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in Task { @MainActor in await self?.refresh() } })
        }
        pollingTask = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                guard let self else { return }
                if ticks % 8 == 0 { await self.refresh() }
                self.visualizer.advance(at: Date.timeIntervalSinceReferenceDate, isPlaying: self.track?.isPlaying == true)
                ticks += 1
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    public func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        observers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        observers = []
        islandState?.removeLiveActivity(id: Self.liveActivityID)
    }

    deinit {
        pollingTask?.cancel()
        observers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        try? FileManager.default.removeItem(at: artworkDirectory)
    }

    public func update(_ value: NowPlayingTrack?) {
        revision += 1
        track = value
        if let value, value.isPlaying {
            islandState?.upsertLiveActivity(LiveActivityItem(
                id: Self.liveActivityID, sourceTab: .media, title: value.title,
                subtitle: value.artist, systemImage: "waveform",
                badgeText: value.source.applicationName,
                progress: value.duration > 0 ? min(1, value.position / value.duration) : nil,
                priority: 50
            ))
        } else {
            islandState?.removeLiveActivity(id: Self.liveActivityID)
        }
    }

    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let currentRevision = revision
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var candidates: [NowPlayingTrack] = []
        for source in MediaSource.allCases where running.contains(source.bundleIdentifier) {
            if source.isBrowser {
                if let result = await browserTrack(source: source) { candidates.append(result) }
            } else {
                let result = await runScript(Self.nativeQuery(source: source))
                if result.succeeded, var value = Self.parseNative(result.stdout, source: source) {
                    if source == .music {
                        if track?.id == value.id { value.artworkURL = track?.artworkURL }
                        else { value.artworkURL = await musicArtwork() }
                    }
                    candidates.append(value)
                }
            }
        }
        guard currentRevision == revision, !Task.isCancelled else { return }
        let playing = candidates.filter(\.isPlaying)
        let preferred = playing.first(where: { $0.id == track?.id }) ?? playing.first
        update(preferred ?? candidates.first(where: { $0.id == track?.id }) ?? candidates.first)
    }

    public func togglePlayPause() async { await command(native: "playpause", javascript: "v.paused ? v.play() : v.pause()") }
    public func next() async { await command(native: "next track", javascript: "v.currentTime = Math.min(v.duration || v.currentTime + 30, v.currentTime + 30)") }
    public func previous() async { await command(native: "previous track", javascript: "v.currentTime = Math.max(0, v.currentTime - 30)") }

    public func seek(to seconds: TimeInterval) async {
        guard seconds.isFinite, let track else { return }
        let value = max(0, track.duration > 0 ? min(seconds, track.duration) : seconds)
        await command(native: "set player position to \(value)", javascript: "v.currentTime = \(value)")
    }

    public func setPlaybackRate(_ rate: Double) async {
        guard rate.isFinite, track?.source.isBrowser == true else { return }
        await command(native: "", javascript: "v.playbackRate = \(min(2, max(0.5, rate)))")
    }

    public func toggleShuffle() async {
        guard let track, !track.source.isBrowser else { return }
        let property = track.source == .spotify ? "shuffling" : "shuffle enabled"
        await command(native: "set \(property) to \(track.isShuffled ? "false" : "true")")
    }

    public func cycleRepeat() async {
        guard let track, !track.source.isBrowser else { return }
        if track.source == .spotify {
            await command(native: "set repeating to \(track.repeatMode == .off ? "true" : "false")")
        } else {
            let next: MediaRepeatMode = track.repeatMode == .off ? .all : track.repeatMode == .all ? .one : .off
            await command(native: "set song repeat to \(next.rawValue)")
        }
    }

    public func toggleFavorite() async {
        guard let track, track.source == .music else { return }
        await command(native: "set \(Self.favoriteProperty) of current track to \(track.isFavorite ? "false" : "true")")
    }

    private func command(native: String, javascript: String = "") async {
        guard let track else { return }
        let script: String
        if track.source.isBrowser {
            guard let window = track.browserWindowID, let tab = track.browserTabIndex else { return }
            let js = "(function(){var vs=Array.from(document.querySelectorAll('video,audio'));var v=vs.find(x=>!x.paused&&!x.ended)||vs.find(x=>x.currentTime>0)||vs[0];if(v){\(javascript);return 'ok';}return '';})()"
            script = Self.browserScript(source: track.source, window: window, tab: tab, javascript: js)
        } else {
            script = "tell application \(Self.quote(track.source.applicationName)) to \(native)"
        }
        let result = await runScript(script)
        errorMessage = result.succeeded ? nil : result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        await refresh()
    }

    private static func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\r") + "\""
    }

    private static func nativeQuery(source: MediaSource) -> String {
        let music = source == .music
        return """
        tell application \(quote(source.applicationName))
            if player state is stopped then return ""
            set t to current track
            set favoriteFlag to false
            set artworkLink to ""
            \(music ? "try\nset favoriteFlag to \(favoriteProperty) of t\nend try" : "set artworkLink to artwork url of t")
            set shuffleFlag to \(music ? "shuffle enabled" : "shuffling")
            set repeatValue to \(music ? "(song repeat as text)" : "(repeating as text)")
            set AppleScript's text item delimiters to ASCII character 31
            return {id of t as text, name of t, artist of t, album of t, (duration of t\(music ? "" : " / 1000")) as text, player position as text, player state as text, artworkLink, shuffleFlag as text, repeatValue, favoriteFlag as text} as text
        end tell
        """
    }

    private static var favoriteProperty: String {
        if #available(macOS 14.0, *) { return "favorited" }
        return "loved"
    }

    public static func parseNative(_ output: String, source: MediaSource) -> NowPlayingTrack? {
        let parts = output.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1f}")
        guard parts.count >= 11, !parts[1].isEmpty else { return nil }
        let repeatMode: MediaRepeatMode = parts[9] == "true" ? .all : MediaRepeatMode(rawValue: parts[9]) ?? .off
        return NowPlayingTrack(id: source.rawValue + ":" + parts[0], title: parts[1], artist: parts[2], album: parts[3],
                               duration: Double(parts[4]) ?? 0, position: Double(parts[5]) ?? 0,
                               isPlaying: parts[6] == "playing", source: source, artworkURL: URL(string: parts[7]),
                               isShuffled: parts[8] == "true", repeatMode: repeatMode, isFavorite: parts[10] == "true")
    }

    private func browserTrack(source: MediaSource) async -> NowPlayingTrack? {
        let listing = await runScript("""
        tell application \(Self.quote(source.applicationName))
            set output to ""
            repeat with w in windows
                repeat with i from 1 to count of tabs of w
                    set output to output & (id of w as text) & ":" & (i as text) & linefeed
                end repeat
            end repeat
            return output
        end tell
        """)
        guard listing.succeeded else { return nil }
        var pausedTrack: NowPlayingTrack?
        for line in listing.stdout.split(whereSeparator: \.isNewline) {
            let values = line.split(separator: ":").compactMap { Int($0) }
            guard values.count == 2 else { continue }
            let retainPaused = track?.source == source && track?.browserWindowID == values[0] && track?.browserTabIndex == values[1]
            let js = """
            (function(){var vs=Array.from(document.querySelectorAll('video,audio'));var v=vs.find(x=>!x.paused&&!x.ended)\(retainPaused ? "||vs.find(x=>x.currentTime>0)" : "");if(!v)return '';var m=navigator.mediaSession&&navigator.mediaSession.metadata;return JSON.stringify({title:(m&&m.title)||document.title,artist:(m&&m.artist)||location.hostname,album:(m&&m.album)||'',duration:isFinite(v.duration)?v.duration:0,position:v.currentTime,rate:v.playbackRate,playing:!v.paused&&!v.ended,artwork:m&&m.artwork&&m.artwork[0]?m.artwork[0].src:null});})()
            """
            let result = await runScript(Self.browserScript(source: source, window: values[0], tab: values[1], javascript: js))
            guard result.succeeded, let data = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
                  let value = try? JSONDecoder().decode(BrowserTrack.self, from: data) else { continue }
            let candidate = NowPlayingTrack(id: "\(source.rawValue):\(values[0]):\(values[1]):\(value.title)",
                                   title: value.title, artist: value.artist, album: value.album,
                                   duration: value.duration, position: value.position, isPlaying: value.playing,
                                   source: source, artworkURL: value.artwork.flatMap(URL.init(string:)),
                                   playbackRate: value.rate, browserTabIndex: values[1], browserWindowID: values[0])
            if candidate.isPlaying { return candidate }
            pausedTrack = candidate
        }
        return pausedTrack
    }

    private func musicArtwork() async -> URL? {
        do { try FileManager.default.createDirectory(at: artworkDirectory, withIntermediateDirectories: true) }
        catch { return nil }
        let url = artworkDirectory.appendingPathComponent(UUID().uuidString + ".image")
        let result = await runScript("""
        set artworkFile to missing value
        try
            tell application "Music" to set artworkData to raw data of artwork 1 of current track
            set artworkFile to open for access POSIX file \(Self.quote(url.path)) with write permission
            set eof artworkFile to 0
            write artworkData to artworkFile
            close access artworkFile
            return "ok"
        on error
            try
                if artworkFile is not missing value then close access artworkFile
            end try
            return ""
        end try
        """)
        return result.succeeded && result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "ok" ? url : nil
    }

    private static func browserScript(source: MediaSource, window: Int, tab: Int, javascript: String) -> String {
        let target = "tab \(tab) of window id \(window)"
        let action = source == .safari
            ? "do JavaScript \(quote(javascript)) in \(target)"
            : "execute \(target) javascript \(quote(javascript))"
        return "tell application \(quote(source.applicationName)) to \(action)"
    }

    private struct BrowserTrack: Decodable {
        let title: String
        let artist: String
        let album: String
        let duration: Double
        let position: Double
        let rate: Double
        let playing: Bool
        let artwork: String?
    }
}
