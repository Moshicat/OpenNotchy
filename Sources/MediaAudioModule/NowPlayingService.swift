import AppKit
import Combine
import Foundation
import OpenNotchyCore

@MainActor
public final class NowPlayingService: ObservableObject {
    public typealias ScriptRunner = (String) async -> ShellResult

    @Published public private(set) var track: NowPlayingTrack?
    @Published public private(set) var errorMessage: String?

    private weak var islandState: IslandState?
    private let mediaRemote: MediaRemoteBridge
    private let runScript: ScriptRunner
    private var pollingTask: Task<Void, Never>?
    private var notificationObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var isRefreshing = false
    private var revision = 0
    private var automationDeniedSources: Set<MediaSource> = []
    private let artworkDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("OpenNotchy-Artwork-\(UUID().uuidString)", isDirectory: true)

    public static let liveActivityID = "media.now-playing"
    private static let automationHint = "Grant Automation access for OpenNotchy in System Settings → Privacy & Security → Automation."

    public init(
        islandState: IslandState? = nil,
        mediaRemote: MediaRemoteBridge = .shared,
        scriptRunner: @escaping ScriptRunner = { await ShellRunner.runAppleScript($0) }
    ) {
        self.islandState = islandState
        self.mediaRemote = mediaRemote
        self.runScript = scriptRunner
    }

    public func start() {
        guard pollingTask == nil else { return }

        if mediaRemote.isAvailable {
            mediaRemote.registerForNotifications(on: .main)
            let mrNames = [
                MediaRemoteBridge.nowPlayingInfoDidChangeNotification,
                MediaRemoteBridge.isPlayingDidChangeNotification,
                MediaRemoteBridge.nowPlayingApplicationDidChangeNotification
            ]
            for name in mrNames {
                notificationObservers.append(
                    NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                        Task { @MainActor in await self?.refresh() }
                    }
                )
            }
        }

        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            distributedObservers.append(
                DistributedNotificationCenter.default().addObserver(
                    forName: Notification.Name(name), object: nil, queue: .main
                ) { [weak self] _ in
                    Task { @MainActor in await self?.refresh() }
                }
            )
        }

        // Low-frequency sync loop (every 4s) for elapsed time and fallback when MediaRemote is silent.
        // Visualizer animation is driven purely in SwiftUI via TimelineView with zero @Published mutations.
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    public func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        notificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        notificationObservers = []
        distributedObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        distributedObservers = []
        if mediaRemote.isAvailable {
            mediaRemote.unregisterForNotifications()
        }
        islandState?.removeLiveActivity(id: Self.liveActivityID)
    }

    deinit {
        pollingTask?.cancel()
        notificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        distributedObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        try? FileManager.default.removeItem(at: artworkDirectory)
    }

    public func update(_ value: NowPlayingTrack?) {
        revision += 1
        if track != value {
            track = value
        }
        if let value, value.isPlaying {
            islandState?.upsertLiveActivity(LiveActivityItem(
                id: Self.liveActivityID,
                sourceTab: .media,
                title: value.title,
                subtitle: value.artist,
                systemImage: "waveform",
                badgeText: value.displaySourceName,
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

        // 1. Primary path: MediaRemote (in-process, zero subprocesses, works system-wide for Music, Spotify, browsers, VLC, etc.)
        if mediaRemote.isAvailable {
            if let info = await mediaRemote.fetchNowPlayingInfo(on: .main) {
                let isPlaying = await mediaRemote.fetchIsPlaying(on: .main)
                if let parsed = MediaRemoteBridge.parseNowPlayingInfo(info, isPlayingOverride: isPlaying) {
                    guard currentRevision == revision, !Task.isCancelled else { return }
                    errorMessage = nil
                    update(parsed)
                    return
                }
            }
        }

        // 2. Optional lightweight fallback: native Music / Spotify AppleScript ONLY if running and not denied (-1743).
        // Never spawns per-tab browser AppleScript loops.
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var candidates: [NowPlayingTrack] = []
        for source in [MediaSource.music, MediaSource.spotify]
            where running.contains(source.bundleIdentifier) && !automationDeniedSources.contains(source) {
            let result = await runScript(Self.nativeQuery(source: source))
            if result.succeeded, var value = Self.parseNative(result.stdout, source: source) {
                if source == .music {
                    if track?.id == value.id { value.artworkURL = track?.artworkURL }
                    else { value.artworkURL = await musicArtwork() }
                }
                candidates.append(value)
            } else if Self.isAutomationDenied(result.stderr) {
                automationDeniedSources.insert(source)
                errorMessage = Self.automationHint
            }
        }

        guard currentRevision == revision, !Task.isCancelled else { return }
        if !candidates.isEmpty {
            errorMessage = nil
        }
        let playing = candidates.filter(\.isPlaying)
        let preferred = playing.first(where: { $0.id == track?.id }) ?? playing.first
        update(preferred ?? candidates.first(where: { $0.id == track?.id }) ?? candidates.first)
    }

    public func togglePlayPause() async {
        if let track, track.isFromMediaRemote, mediaRemote.isAvailable {
            mediaRemote.sendCommand(.togglePlayPause)
            await scheduleMediaRemoteSync()
            return
        }
        await nativeCommand("playpause")
    }

    public func next() async {
        if let track, track.isFromMediaRemote, mediaRemote.isAvailable {
            mediaRemote.sendCommand(.nextTrack)
            await scheduleMediaRemoteSync()
            return
        }
        await nativeCommand("next track")
    }

    public func previous() async {
        if let track, track.isFromMediaRemote, mediaRemote.isAvailable {
            mediaRemote.sendCommand(.previousTrack)
            await scheduleMediaRemoteSync()
            return
        }
        await nativeCommand("previous track")
    }

    public func seek(to seconds: TimeInterval) async {
        guard seconds.isFinite, let track else { return }
        let value = max(0, track.duration > 0 ? min(seconds, track.duration) : seconds)
        if track.isFromMediaRemote, mediaRemote.isAvailable {
            mediaRemote.setElapsedTime(value)
            var updated = track
            updated.position = value
            update(updated)
            await scheduleMediaRemoteSync()
            return
        }
        await nativeCommand("set player position to \(value)")
    }

    public func toggleShuffle() async {
        guard let track, track.source == .music || track.source == .spotify else { return }
        let property = track.source == .spotify ? "shuffling" : "shuffle enabled"
        await nativeCommand("set \(property) to \(track.isShuffled ? "false" : "true")")
    }

    public func cycleRepeat() async {
        guard let track, track.source == .music || track.source == .spotify else { return }
        if track.source == .spotify {
            await nativeCommand("set repeating to \(track.repeatMode == .off ? "true" : "false")")
        } else {
            let next: MediaRepeatMode = track.repeatMode == .off ? .all : track.repeatMode == .all ? .one : .off
            await nativeCommand("set song repeat to \(next.rawValue)")
        }
    }

    public func toggleFavorite() async {
        guard let track, track.source == .music else { return }
        await nativeCommand("set \(Self.favoriteProperty) of current track to \(track.isFavorite ? "false" : "true")")
    }

    private func scheduleMediaRemoteSync() async {
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard !Task.isCancelled else { return }
        await refresh()
    }

    private func nativeCommand(_ command: String) async {
        guard let track, track.source == .music || track.source == .spotify else { return }
        let script = "tell application \(Self.quote(track.source.applicationName)) to \(command)"
        let result = await runScript(script)
        if result.succeeded {
            errorMessage = nil
        } else if Self.isAutomationDenied(result.stderr) {
            automationDeniedSources.insert(track.source)
            errorMessage = Self.automationHint
        } else {
            errorMessage = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refresh()
    }

    public nonisolated static func isAutomationDenied(_ stderr: String) -> Bool {
        stderr.contains("-1743") || stderr.localizedCaseInsensitiveContains("not authorized to send apple events")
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
        return NowPlayingTrack(
            id: source.rawValue + ":" + parts[0],
            title: parts[1],
            artist: parts[2],
            album: parts[3],
            duration: Double(parts[4]) ?? 0,
            position: Double(parts[5]) ?? 0,
            isPlaying: parts[6] == "playing",
            source: source,
            artworkURL: URL(string: parts[7]),
            isShuffled: parts[8] == "true",
            repeatMode: repeatMode,
            isFavorite: parts[10] == "true"
        )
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
}
