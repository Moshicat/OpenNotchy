import Foundation

public enum MediaSource: String, CaseIterable, Sendable {
    case music, spotify, safari, chrome, brave, edge, vivaldi, system

    public var applicationName: String {
        switch self {
        case .music: return "Music"
        case .spotify: return "Spotify"
        case .safari: return "Safari"
        case .chrome: return "Google Chrome"
        case .brave: return "Brave Browser"
        case .edge: return "Microsoft Edge"
        case .vivaldi: return "Vivaldi"
        case .system: return "Now Playing"
        }
    }

    public var bundleIdentifier: String {
        switch self {
        case .music: return "com.apple.Music"
        case .spotify: return "com.spotify.client"
        case .safari: return "com.apple.Safari"
        case .chrome: return "com.google.Chrome"
        case .brave: return "com.brave.Browser"
        case .edge: return "com.microsoft.edgemac"
        case .vivaldi: return "com.vivaldi.Vivaldi"
        case .system: return ""
        }
    }

    public var isBrowser: Bool {
        switch self {
        case .safari, .chrome, .brave, .edge, .vivaldi: return true
        case .music, .spotify, .system: return false
        }
    }

    public static func from(bundleIdentifier: String?) -> MediaSource {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return .system }
        return Self.allCases.first(where: { $0.bundleIdentifier == bundleIdentifier }) ?? .system
    }
}

public enum MediaRepeatMode: String, CaseIterable, Sendable {
    case off, all, one
}

public struct NowPlayingTrack: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String
    public var duration: TimeInterval
    public var position: TimeInterval
    public var isPlaying: Bool
    public var source: MediaSource
    public var artworkURL: URL?
    public var artworkData: Data?
    public var playbackRate: Double
    public var isShuffled: Bool
    public var repeatMode: MediaRepeatMode
    public var isFavorite: Bool
    public var browserTabIndex: Int?
    public var browserWindowID: Int?
    public var appName: String?
    public var isFromMediaRemote: Bool

    public var displaySourceName: String {
        if let appName, !appName.isEmpty { return appName }
        return source.applicationName
    }

    public init(id: String, title: String, artist: String = "", album: String = "",
                duration: TimeInterval = 0, position: TimeInterval = 0,
                isPlaying: Bool = false, source: MediaSource = .music,
                artworkURL: URL? = nil, artworkData: Data? = nil,
                playbackRate: Double = 1,
                isShuffled: Bool = false, repeatMode: MediaRepeatMode = .off,
                isFavorite: Bool = false, browserTabIndex: Int? = nil,
                browserWindowID: Int? = nil, appName: String? = nil,
                isFromMediaRemote: Bool = false) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.position = position.isFinite ? max(0, position) : 0
        self.isPlaying = isPlaying
        self.source = source
        self.artworkURL = artworkURL
        self.artworkData = artworkData
        self.playbackRate = playbackRate.isFinite ? min(2, max(0.5, playbackRate)) : 1
        self.isShuffled = isShuffled
        self.repeatMode = repeatMode
        self.isFavorite = isFavorite
        self.browserTabIndex = browserTabIndex
        self.browserWindowID = browserWindowID
        self.appName = appName
        self.isFromMediaRemote = isFromMediaRemote
    }
}

public enum PlaybackTime {
    public static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "0:00" }
        let total = Int(seconds)
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

public struct AudioVisualizerModel: Equatable, Sendable {
    public private(set) var bars: [Double] = Array(repeating: 0.15, count: 5)
    public init() {}

    public static func barHeights(at time: TimeInterval, isPlaying: Bool) -> [Double] {
        (0..<5).map { index in
            isPlaying ? 0.2 + abs(sin(time * (3.1 + Double(index) * 0.43) + Double(index))) * 0.8 : 0.15
        }
    }

    public mutating func advance(at time: TimeInterval, isPlaying: Bool) {
        bars = Self.barHeights(at: time, isPlaying: isPlaying)
    }
}
