import Foundation
import Combine

public struct LyricLine: Equatable, Sendable, Identifiable {
    public let timestamp: TimeInterval
    public let text: String
    public let sequence: Int
    public var id: Int { sequence }
    public init(timestamp: TimeInterval, text: String, sequence: Int = 0) {
        self.timestamp = timestamp
        self.text = text
        self.sequence = sequence
    }
}

public enum LRCParser {
    public static func parse(_ text: String) -> [LyricLine] {
        guard let expression = try? NSRegularExpression(pattern: #"\[(\d+):([0-5]\d)(?:[\.:](\d{1,3}))?\]"#),
              let offsetExpression = try? NSRegularExpression(pattern: #"\[offset:([+-]?\d+)\]"#, options: .caseInsensitive)
        else { return [] }
        let nsText = text as NSString
        let offsetMatch = offsetExpression.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length))
        let offset = offsetMatch.flatMap { Double(nsText.substring(with: $0.range(at: 1))) }.map { $0 / 1000 } ?? 0
        var entries: [(Double, String, Int)] = []
        for line in text.components(separatedBy: .newlines) {
            let value = line as NSString
            let matches = expression.matches(in: line, range: NSRange(location: 0, length: value.length))
            guard let last = matches.last else { continue }
            let content = value.substring(from: NSMaxRange(last.range)).trimmingCharacters(in: .whitespaces)
            for match in matches {
                let minutes = Double(value.substring(with: match.range(at: 1))) ?? 0
                let seconds = Double(value.substring(with: match.range(at: 2))) ?? 0
                let fractionRange = match.range(at: 3)
                let fraction = fractionRange.location == NSNotFound ? "" : value.substring(with: fractionRange)
                let fractionalSeconds = Double("0." + fraction) ?? 0
                entries.append((max(0, minutes * 60 + seconds + fractionalSeconds + offset), content, entries.count))
            }
        }
        return entries.sorted { $0.0 == $1.0 ? $0.2 < $1.2 : $0.0 < $1.0 }
            .enumerated().map { LyricLine(timestamp: $0.element.0, text: $0.element.1, sequence: $0.offset) }
    }

    public static func activeLineIndex(at position: TimeInterval, in lines: [LyricLine]) -> Int? {
        guard position.isFinite, !lines.isEmpty, position >= lines[0].timestamp else { return nil }
        var low = 0
        var high = lines.count
        while low < high {
            let mid = low + (high - low) / 2
            if lines[mid].timestamp <= position { low = mid + 1 } else { high = mid }
        }
        return low - 1
    }
}

@MainActor
public final class SyncedLyricsService: ObservableObject {
    @Published public private(set) var lines: [LyricLine] = []
    @Published public private(set) var isLoading = false
    @Published public private(set) var errorMessage: String?
    private var requestID = UUID()
    private let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public func load(lrc: String) {
        requestID = UUID()
        isLoading = false
        errorMessage = nil
        lines = LRCParser.parse(lrc)
    }

    public func clear() {
        requestID = UUID()
        lines = []
        isLoading = false
        errorMessage = nil
    }

    public func activeLineIndex(at position: TimeInterval) -> Int? {
        LRCParser.activeLineIndex(at: position, in: lines)
    }

    public func fetchLyrics(for track: NowPlayingTrack) async {
        let id = UUID()
        requestID = id
        lines = []
        errorMessage = nil
        guard !track.title.isEmpty, !track.artist.isEmpty else { isLoading = false; return }
        isLoading = true
        defer { if requestID == id { isLoading = false } }
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist)
        ]
        if !track.album.isEmpty { components.queryItems?.append(URLQueryItem(name: "album_name", value: track.album)) }
        if track.duration > 0 { components.queryItems?.append(URLQueryItem(name: "duration", value: String(Int(track.duration)))) }
        guard let url = components.url else { return }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue("OpenNotchy/1.0 (https://github.com/Moshicat/OpenNotchy)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            guard requestID == id, !Task.isCancelled else { return }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                errorMessage = "No synced lyrics found."
                return
            }
            let result = try JSONDecoder().decode(LyricsResponse.self, from: data)
            lines = LRCParser.parse(result.syncedLyrics ?? "")
            if lines.isEmpty { errorMessage = result.instrumental == true ? "Instrumental track" : "No synced lyrics available." }
        } catch {
            if requestID == id, !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    private struct LyricsResponse: Decodable {
        let syncedLyrics: String?
        let instrumental: Bool?
    }
}
