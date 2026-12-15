import XCTest
import OpenNotchyCore
@testable import MediaAudioModule

final class LRCParserTests: XCTestCase {
    func testTimestampPrecisionAndMetadata() {
        let result = LRCParser.parse("[ar:Artist]\n[00:01.5] One\n[01:02.25]Two\n[02:03.125]Three\n[00:99.00]invalid")
        XCTAssertEqual(result.map(\.text), ["One", "Two", "Three"])
        XCTAssertEqual(result.map(\.timestamp), [1.5, 62.25, 123.125])
        XCTAssertEqual(result.map(\.id), [0, 1, 2])
    }
    func testMultipleTagsSortingAndOffset() {
        let result = LRCParser.parse("[offset:-500]\n[00:10.00][00:20.00]chorus\n[00:00.20]intro\n[00:15]middle")
        XCTAssertEqual(result.map(\.timestamp), [0, 9.5, 14.5, 19.5])
        XCTAssertEqual(result.map(\.text), ["intro", "chorus", "middle", "chorus"])
    }
    func testMalformedAndEmpty() {
        XCTAssertTrue(LRCParser.parse("").isEmpty)
        XCTAssertTrue(LRCParser.parse("[ar:Name]\n[garbage]word\n[xx:yy]bad").isEmpty)
        XCTAssertEqual(LRCParser.parse("[00:01.00]").first?.text, "")
    }
    func testActiveLineBoundariesAndDuplicateTimes() {
        let lines = LRCParser.parse("[00:02]one\n[00:04]two\n[00:04]translation\n[00:06]three")
        XCTAssertNil(LRCParser.activeLineIndex(at: 1.99, in: lines))
        XCTAssertEqual(LRCParser.activeLineIndex(at: 2, in: lines), 0)
        XCTAssertEqual(LRCParser.activeLineIndex(at: 4, in: lines), 2)
        XCTAssertEqual(LRCParser.activeLineIndex(at: 100, in: lines), 3)
        XCTAssertNil(LRCParser.activeLineIndex(at: .nan, in: lines))
        XCTAssertNil(LRCParser.activeLineIndex(at: 1, in: []))
    }
}

final class MediaMathTests: XCTestCase {
    func testPlaybackFormatting() {
        XCTAssertEqual(PlaybackTime.format(0), "0:00")
        XCTAssertEqual(PlaybackTime.format(65.9), "1:05")
        XCTAssertEqual(PlaybackTime.format(3661), "1:01:01")
        XCTAssertEqual(PlaybackTime.format(-5), "0:00")
        XCTAssertEqual(PlaybackTime.format(.infinity), "0:00")
        XCTAssertEqual(PlaybackTime.format(.nan), "0:00")
    }
    func testEqualizerClampingAndGain() {
        var eq = ThreeBandEQ(bass: -100, mid: 40, treble: .nan)
        XCTAssertEqual(eq.bass, -12)
        XCTAssertEqual(eq.mid, 12)
        XCTAssertEqual(eq.treble, 0)
        eq.bass = 20
        eq.mid = -20
        XCTAssertEqual(eq.bass, 12)
        XCTAssertEqual(eq.mid, -12)
        XCTAssertEqual(ThreeBandEQ.linearGain(decibels: 0), 1, accuracy: 0.00001)
        XCTAssertEqual(ThreeBandEQ.linearGain(decibels: 6), 1.995262, accuracy: 0.00001)
        XCTAssertEqual(ThreeBandEQ.linearGain(decibels: -6), 0.501187, accuracy: 0.00001)
    }
    func testVolumeClampAndMute() {
        var session = AppAudioSession(id: 42, name: "Player", bundleIdentifier: "player", volume: 9)
        XCTAssertEqual(session.volume, 1.5)
        session.volume = -1
        XCTAssertEqual(session.effectiveGain, 0)
        session.volume = 1.2
        session.isMuted = true
        XCTAssertEqual(session.effectiveGain, 0)
        session.isMuted = false
        XCTAssertEqual(session.effectiveGain, 1.2)
    }
    func testVisualizerAlwaysHasFiveNormalizedBars() {
        var model = AudioVisualizerModel()
        model.advance(at: 100, isPlaying: true)
        XCTAssertEqual(model.bars.count, 5)
        XCTAssertTrue(model.bars.allSatisfy { (0...1).contains($0) })
        model.advance(at: 101, isPlaying: false)
        XCTAssertEqual(model.bars, Array(repeating: 0.15, count: 5))
    }
}

final class NowPlayingTests: XCTestCase {
    @MainActor func testPlayingUpdatesLiveActivityWithoutRemovingOthers() {
        let island = IslandState()
        island.upsertLiveActivity(LiveActivityItem(id: "other", sourceTab: .productivity, title: "Timer", systemImage: "timer"))
        let service = NowPlayingService(islandState: island, scriptRunner: { _ in ShellResult(stdout: "", stderr: "", exitCode: 0) })
        var track = NowPlayingTrack(id: "1", title: "Song", artist: "Artist", duration: 100, position: 25, isPlaying: true)
        service.update(track)
        XCTAssertEqual(service.track?.title, "Song")
        XCTAssertEqual(island.liveActivities.count, 2)
        XCTAssertEqual(island.primaryLiveActivity?.progress, 0.25)
        track.isPlaying = false
        service.update(track)
        XCTAssertEqual(island.liveActivities.map(\.id), ["other"])
        service.update(nil)
        XCTAssertNil(service.track)
    }
    @MainActor func testNativeSnapshotParsing() {
        let value = ["123", "Song", "Artist", "Album", "180", "12.5", "playing", "https://example.com/a.jpg", "true", "one", "true"].joined(separator: "\u{1f}")
        let track = NowPlayingService.parseNative(value, source: .music)
        XCTAssertEqual(track?.id, "music:123")
        XCTAssertEqual(track?.position, 12.5)
        XCTAssertEqual(track?.duration, 180)
        XCTAssertEqual(track?.repeatMode, .one)
        XCTAssertEqual(track?.isFavorite, true)
        XCTAssertEqual(track?.isShuffled, true)
        XCTAssertNil(NowPlayingService.parseNative("", source: .spotify))
    }
    @MainActor func testLyricsServiceLoadAndClear() {
        let service = SyncedLyricsService()
        service.load(lrc: "[00:01]hello\n[00:02]world")
        XCTAssertEqual(service.activeLineIndex(at: 1.5), 0)
        XCTAssertEqual(service.lines.count, 2)
        service.clear()
        XCTAssertTrue(service.lines.isEmpty)
        XCTAssertNil(service.activeLineIndex(at: 3))
    }
    func testTrackSanitizesInvalidTimesAndRate() {
        let track = NowPlayingTrack(id: "x", title: "X", duration: .infinity, position: -1, playbackRate: 99)
        XCTAssertEqual(track.duration, 0)
        XCTAssertEqual(track.position, 0)
        XCTAssertEqual(track.playbackRate, 2)
    }

    func testMediaRemoteDictionaryParsingAndTimestampInterpolation() {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let now = baseDate.addingTimeInterval(10)
        let artworkBytes = Data([0x89, 0x50, 0x4E, 0x47])
        let info: [String: Any] = [
            MediaRemoteBridge.InfoKey.title: "Midnight City",
            MediaRemoteBridge.InfoKey.artist: "M83",
            MediaRemoteBridge.InfoKey.album: "Hurry Up, We're Dreaming",
            MediaRemoteBridge.InfoKey.duration: 243.0,
            MediaRemoteBridge.InfoKey.elapsedTime: 30.0,
            MediaRemoteBridge.InfoKey.playbackRate: 1.0,
            MediaRemoteBridge.InfoKey.artworkData: artworkBytes,
            MediaRemoteBridge.InfoKey.timestamp: baseDate,
            MediaRemoteBridge.InfoKey.uniqueIdentifier: 98765
        ]

        let track = MediaRemoteBridge.parseNowPlayingInfo(info, now: now)
        XCTAssertEqual(track?.id, "mr:98765")
        XCTAssertEqual(track?.title, "Midnight City")
        XCTAssertEqual(track?.artist, "M83")
        XCTAssertEqual(track?.album, "Hurry Up, We're Dreaming")
        XCTAssertEqual(track?.duration, 243.0)
        XCTAssertEqual(track?.position ?? -1, 40.0, accuracy: 0.001)
        XCTAssertEqual(track?.isPlaying, true)
        XCTAssertEqual(track?.artworkData, artworkBytes)
        XCTAssertEqual(track?.isFromMediaRemote, true)

        let paused = MediaRemoteBridge.parseNowPlayingInfo(info, isPlayingOverride: false, now: now)
        XCTAssertEqual(paused?.isPlaying, false)
        XCTAssertEqual(paused?.position ?? -1, 30.0, accuracy: 0.001)
    }

    func testMediaRemoteDictionaryRejectsEmptyTitle() {
        XCTAssertNil(MediaRemoteBridge.parseNowPlayingInfo([:]))
        XCTAssertNil(MediaRemoteBridge.parseNowPlayingInfo([MediaRemoteBridge.InfoKey.title: "   "]))
    }

    func testAutomationDeniedDetection() {
        XCTAssertTrue(NowPlayingService.isAutomationDenied("execution error: Not authorized to send Apple events to Music. (-1743)"))
        XCTAssertFalse(NowPlayingService.isAutomationDenied("Music got an error: Can't get current track."))
    }
}
