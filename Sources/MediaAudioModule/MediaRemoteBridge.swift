import Darwin
import Foundation

public enum MediaRemoteCommand: UInt32, Sendable {
    case play = 0
    case pause = 1
    case togglePlayPause = 2
    case stop = 3
    case nextTrack = 4
    case previousTrack = 5
}

/// Dynamically loads macOS's private MediaRemote.framework via dlopen/dlsym so OpenNotchy
/// can read and control system-wide Now Playing media (Music, Spotify, browsers, VLC, etc.)
/// without spawning subprocesses or triggering Automation permission prompts.
public final class MediaRemoteBridge: @unchecked Sendable {
    public static let shared = MediaRemoteBridge()

    public static let nowPlayingInfoDidChangeNotification = Notification.Name(
        "kMRMediaRemoteNowPlayingInfoDidChangeNotification"
    )
    public static let isPlayingDidChangeNotification = Notification.Name(
        "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"
    )
    public static let nowPlayingApplicationDidChangeNotification = Notification.Name(
        "kMRMediaRemoteNowPlayingApplicationDidChangeNotification"
    )

    public enum InfoKey {
        public static let title = "kMRMediaRemoteNowPlayingInfoTitle"
        public static let artist = "kMRMediaRemoteNowPlayingInfoArtist"
        public static let album = "kMRMediaRemoteNowPlayingInfoAlbum"
        public static let duration = "kMRMediaRemoteNowPlayingInfoDuration"
        public static let elapsedTime = "kMRMediaRemoteNowPlayingInfoElapsedTime"
        public static let playbackRate = "kMRMediaRemoteNowPlayingInfoPlaybackRate"
        public static let artworkData = "kMRMediaRemoteNowPlayingInfoArtworkData"
        public static let timestamp = "kMRMediaRemoteNowPlayingInfoTimestamp"
        public static let uniqueIdentifier = "kMRMediaRemoteNowPlayingInfoUniqueIdentifier"
    }

    private typealias GetNowPlayingInfoFunc = @convention(c) (
        DispatchQueue,
        @escaping @convention(block) (CFDictionary?) -> Void
    ) -> Void
    private typealias GetIsPlayingFunc = @convention(c) (
        DispatchQueue,
        @escaping @convention(block) (UInt8) -> Void
    ) -> Void
    private typealias SendCommandFunc = @convention(c) (UInt32, CFDictionary?) -> UInt8
    private typealias SetElapsedTimeFunc = @convention(c) (Double) -> Void
    private typealias RegisterNotificationsFunc = @convention(c) (DispatchQueue) -> Void
    private typealias UnregisterNotificationsFunc = @convention(c) () -> Void

    private let handle: UnsafeMutableRawPointer?
    private let getNowPlayingInfoFn: GetNowPlayingInfoFunc?
    private let getIsPlayingFn: GetIsPlayingFunc?
    private let sendCommandFn: SendCommandFunc?
    private let setElapsedTimeFn: SetElapsedTimeFunc?
    private let registerNotificationsFn: RegisterNotificationsFunc?
    private let unregisterNotificationsFn: UnregisterNotificationsFunc?

    public var isAvailable: Bool {
        getNowPlayingInfoFn != nil
    }

    private init() {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        let loaded = dlopen(path, RTLD_LAZY)
        self.handle = loaded
        guard let loaded else {
            self.getNowPlayingInfoFn = nil
            self.getIsPlayingFn = nil
            self.sendCommandFn = nil
            self.setElapsedTimeFn = nil
            self.registerNotificationsFn = nil
            self.unregisterNotificationsFn = nil
            return
        }
        self.getNowPlayingInfoFn = Self.loadSymbol(loaded, name: "MRMediaRemoteGetNowPlayingInfo", as: GetNowPlayingInfoFunc.self)
        self.getIsPlayingFn = Self.loadSymbol(loaded, name: "MRMediaRemoteGetNowPlayingApplicationIsPlaying", as: GetIsPlayingFunc.self)
        self.sendCommandFn = Self.loadSymbol(loaded, name: "MRMediaRemoteSendCommand", as: SendCommandFunc.self)
        self.setElapsedTimeFn = Self.loadSymbol(loaded, name: "MRMediaRemoteSetElapsedTime", as: SetElapsedTimeFunc.self)
        self.registerNotificationsFn = Self.loadSymbol(loaded, name: "MRMediaRemoteRegisterForNowPlayingNotifications", as: RegisterNotificationsFunc.self)
        self.unregisterNotificationsFn = Self.loadSymbol(loaded, name: "MRMediaRemoteUnregisterForNowPlayingNotifications", as: UnregisterNotificationsFunc.self)
    }

    private static func loadSymbol<T>(_ handle: UnsafeMutableRawPointer, name: String, as type: T.Type) -> T? {
        guard let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    public func registerForNotifications(on queue: DispatchQueue = .main) {
        registerNotificationsFn?(queue)
    }

    public func unregisterForNotifications() {
        unregisterNotificationsFn?()
    }

    private final class OneShotContinuation<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Never>?

        init(_ continuation: CheckedContinuation<T, Never>) {
            self.continuation = continuation
        }

        func resume(returning value: T) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: value)
        }
    }

    public func fetchNowPlayingInfo(
        on queue: DispatchQueue = .main,
        timeout: TimeInterval = 1.5
    ) async -> [String: Any]? {
        guard let fn = getNowPlayingInfoFn else { return nil }
        return await withCheckedContinuation { continuation in
            let box = OneShotContinuation<[String: Any]?>(continuation)
            queue.asyncAfter(deadline: .now() + max(0.1, timeout)) {
                box.resume(returning: nil)
            }
            fn(queue) { cfDict in
                let dict = cfDict as? [String: Any]
                box.resume(returning: dict)
            }
        }
    }

    public func fetchIsPlaying(
        on queue: DispatchQueue = .main,
        timeout: TimeInterval = 1.5
    ) async -> Bool? {
        guard let fn = getIsPlayingFn else { return nil }
        return await withCheckedContinuation { continuation in
            let box = OneShotContinuation<Bool?>(continuation)
            queue.asyncAfter(deadline: .now() + max(0.1, timeout)) {
                box.resume(returning: nil)
            }
            fn(queue) { flag in
                box.resume(returning: flag != 0)
            }
        }
    }

    @discardableResult
    public func sendCommand(_ command: MediaRemoteCommand) -> Bool {
        guard let fn = sendCommandFn else { return false }
        return fn(command.rawValue, nil) != 0
    }

    public func setElapsedTime(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        setElapsedTimeFn?(seconds)
    }

    /// Pure parser converting a MediaRemote Now Playing info dictionary into a `NowPlayingTrack`.
    public static func parseNowPlayingInfo(
        _ info: [String: Any],
        isPlayingOverride: Bool? = nil,
        source: MediaSource = .system,
        appName: String? = nil,
        now: Date = Date()
    ) -> NowPlayingTrack? {
        guard let rawTitle = info[InfoKey.title] as? String else { return nil }
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let artist = (info[InfoKey.artist] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let album = (info[InfoKey.album] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = doubleValue(info[InfoKey.duration]) ?? 0
        let rawElapsed = doubleValue(info[InfoKey.elapsedTime]) ?? 0
        let rawRate = doubleValue(info[InfoKey.playbackRate])
        let isPlaying = isPlayingOverride ?? ((rawRate ?? 0) > 0)
        let playbackRate = (rawRate ?? 1.0) > 0 ? (rawRate ?? 1.0) : 1.0

        var position = max(0, rawElapsed)
        if isPlaying, let timestamp = info[InfoKey.timestamp] as? Date {
            let delta = max(0, now.timeIntervalSince(timestamp))
            position += delta * playbackRate
        }
        if duration > 0 {
            position = min(position, duration)
        }

        let artworkData = info[InfoKey.artworkData] as? Data
        let uniquePart: String
        if let unique = info[InfoKey.uniqueIdentifier] {
            uniquePart = String(describing: unique)
        } else {
            uniquePart = "\(title):\(artist)"
        }

        return NowPlayingTrack(
            id: "mr:\(uniquePart)",
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            position: position,
            isPlaying: isPlaying,
            source: source,
            artworkURL: nil,
            artworkData: artworkData,
            playbackRate: playbackRate,
            appName: appName,
            isFromMediaRemote: true
        )
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let double = value as? Double { return double.isFinite ? double : nil }
        if let number = value as? NSNumber {
            let v = number.doubleValue
            return v.isFinite ? v : nil
        }
        return nil
    }
}
