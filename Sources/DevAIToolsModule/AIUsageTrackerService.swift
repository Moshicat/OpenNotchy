import Foundation
import SwiftUI
import OpenNotchyCore

/// Supported AI coding providers tracked in the Dev & AI notch tab.
public enum AIProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case claudeCode
    case codex
    case cursor
    case githubCopilot

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .cursor: return "Cursor"
        case .githubCopilot: return "GitHub Copilot"
        }
    }

    public var systemImage: String {
        switch self {
        case .claudeCode: return "sparkles"
        case .codex: return "terminal.fill"
        case .cursor: return "cursorarrow.rays"
        case .githubCopilot: return "chevron.left.forwardslash.chevron.right"
        }
    }

    public var accentColor: Color {
        switch self {
        case .claudeCode: return NotchTheme.accentOrange
        case .codex: return NotchTheme.accentGreen
        case .cursor: return NotchTheme.accentBlue
        case .githubCopilot: return NotchTheme.accentPurple
        }
    }

    public var keychainAccount: String {
        "devai.apikey.\(rawValue)"
    }

    public var defaultWindowHours: Double {
        switch self {
        case .claudeCode: return 5.0
        case .codex: return 5.0
        case .cursor: return 24.0
        case .githubCopilot: return 24.0
        }
    }

    public var defaultTokenBudget: Int {
        switch self {
        case .claudeCode: return 2_000_000
        case .codex: return 2_000_000
        case .cursor: return 1_500_000
        case .githubCopilot: return 1_000_000
        }
    }
}

/// Token pricing per 1,000,000 tokens in USD.
public struct AIModelPricing: Equatable, Sendable {
    public let inputPerMillion: Double
    public let outputPerMillion: Double
    public let cacheReadPerMillion: Double
    public let cacheWritePerMillion: Double

    public init(
        inputPerMillion: Double,
        outputPerMillion: Double,
        cacheReadPerMillion: Double = 0,
        cacheWritePerMillion: Double = 0
    ) {
        self.inputPerMillion = inputPerMillion
        self.outputPerMillion = outputPerMillion
        self.cacheReadPerMillion = cacheReadPerMillion
        self.cacheWritePerMillion = cacheWritePerMillion
    }

    public func estimatedCost(
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0
    ) -> Double {
        let inputCost = (Double(max(0, inputTokens)) / 1_000_000.0) * inputPerMillion
        let outputCost = (Double(max(0, outputTokens)) / 1_000_000.0) * outputPerMillion
        let cacheReadCost = (Double(max(0, cacheReadTokens)) / 1_000_000.0) * cacheReadPerMillion
        let cacheWriteCost = (Double(max(0, cacheWriteTokens)) / 1_000_000.0) * cacheWritePerMillion
        return inputCost + outputCost + cacheReadCost + cacheWriteCost
    }

    public static func pricing(for model: String) -> AIModelPricing {
        let lower = model.lowercased()
        if lower.contains("opus") {
            return AIModelPricing(
                inputPerMillion: 15.0,
                outputPerMillion: 75.0,
                cacheReadPerMillion: 1.5,
                cacheWritePerMillion: 18.75
            )
        }
        if lower.contains("sonnet") {
            return AIModelPricing(
                inputPerMillion: 3.0,
                outputPerMillion: 15.0,
                cacheReadPerMillion: 0.3,
                cacheWritePerMillion: 3.75
            )
        }
        if lower.contains("haiku") {
            return AIModelPricing(
                inputPerMillion: 0.8,
                outputPerMillion: 4.0,
                cacheReadPerMillion: 0.08,
                cacheWritePerMillion: 1.0
            )
        }
        if lower.contains("o3") || lower.contains("o1") {
            return AIModelPricing(
                inputPerMillion: 10.0,
                outputPerMillion: 40.0,
                cacheReadPerMillion: 2.5,
                cacheWritePerMillion: 0
            )
        }
        if lower.contains("o4-mini") || lower.contains("mini") {
            return AIModelPricing(
                inputPerMillion: 1.1,
                outputPerMillion: 4.4,
                cacheReadPerMillion: 0.275,
                cacheWritePerMillion: 0
            )
        }
        if lower.contains("gpt-5") || lower.contains("codex") || lower.contains("gpt-4.1") {
            return AIModelPricing(
                inputPerMillion: 2.0,
                outputPerMillion: 8.0,
                cacheReadPerMillion: 0.5,
                cacheWritePerMillion: 0
            )
        }
        if lower.contains("gpt-4o") {
            return AIModelPricing(
                inputPerMillion: 2.5,
                outputPerMillion: 10.0,
                cacheReadPerMillion: 1.25,
                cacheWritePerMillion: 0
            )
        }
        return AIModelPricing(
            inputPerMillion: 2.5,
            outputPerMillion: 10.0,
            cacheReadPerMillion: 0.3,
            cacheWritePerMillion: 0
        )
    }
}

/// Single parsed usage event from a provider's local session logs.
public struct AIUsageEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let provider: AIProvider
    public let timestamp: Date
    public let model: String
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let costUSD: Double

    public var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens
    }

    public init(
        id: String = UUID().uuidString,
        provider: AIProvider,
        timestamp: Date,
        model: String,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0,
        costUSD: Double
    ) {
        self.id = id
        self.provider = provider
        self.timestamp = timestamp
        self.model = model
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.costUSD = costUSD
    }
}

/// Time-bucketed token usage for mini bar charts.
public struct AIUsageBucket: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let startDate: Date
    public let totalTokens: Int
    public let costUSD: Double

    public init(
        id: String,
        label: String,
        startDate: Date,
        totalTokens: Int,
        costUSD: Double
    ) {
        self.id = id
        self.label = label
        self.startDate = startDate
        self.totalTokens = totalTokens
        self.costUSD = costUSD
    }
}

/// Aggregated usage summary for a single AI provider.
public struct AIProviderSummary: Identifiable, Equatable, Sendable {
    public let id: AIProvider
    public let provider: AIProvider
    public let totalInputTokens: Int
    public let totalOutputTokens: Int
    public let totalCacheTokens: Int
    public let totalTokens: Int
    public let estimatedCostUSD: Double
    public let windowTokensUsed: Int
    public let windowTokenLimit: Int
    public let windowProgress: Double
    public let windowResetDate: Date?
    public let entryCount: Int
    public let lastActivity: Date?
    public let hasAPIKey: Bool
    public let buckets: [AIUsageBucket]

    public init(
        provider: AIProvider,
        totalInputTokens: Int = 0,
        totalOutputTokens: Int = 0,
        totalCacheTokens: Int = 0,
        totalTokens: Int = 0,
        estimatedCostUSD: Double = 0,
        windowTokensUsed: Int = 0,
        windowTokenLimit: Int = 1_000_000,
        windowProgress: Double = 0,
        windowResetDate: Date? = nil,
        entryCount: Int = 0,
        lastActivity: Date? = nil,
        hasAPIKey: Bool = false,
        buckets: [AIUsageBucket] = []
    ) {
        self.id = provider
        self.provider = provider
        self.totalInputTokens = totalInputTokens
        self.totalOutputTokens = totalOutputTokens
        self.totalCacheTokens = totalCacheTokens
        self.totalTokens = totalTokens
        self.estimatedCostUSD = estimatedCostUSD
        self.windowTokensUsed = windowTokensUsed
        self.windowTokenLimit = windowTokenLimit
        self.windowProgress = windowProgress
        self.windowResetDate = windowResetDate
        self.entryCount = entryCount
        self.lastActivity = lastActivity
        self.hasAPIKey = hasAPIKey
        self.buckets = buckets
    }
}

/// User-configurable provider visibility and display order.
public struct AIProviderPreferences: Codable, Equatable, Sendable {
    public var orderedProviders: [AIProvider]
    public var hiddenProviders: Set<AIProvider>

    public init(
        orderedProviders: [AIProvider] = AIProvider.allCases,
        hiddenProviders: Set<AIProvider> = []
    ) {
        var normalized = orderedProviders
        for provider in AIProvider.allCases where !normalized.contains(provider) {
            normalized.append(provider)
        }
        self.orderedProviders = normalized
        self.hiddenProviders = hiddenProviders
    }

    public func isVisible(_ provider: AIProvider) -> Bool {
        !hiddenProviders.contains(provider)
    }
}

/// Pure log parser and rolling-window calculator for AI provider session files.
public enum AIUsageLogParser {
    public static func parseISO8601Date(_ string: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    /// Parses Claude Code JSONL logs from `~/.claude/projects/**/*.jsonl`.
    public static func parseClaudeJSONL(_ content: String, referenceDate: Date = Date()) -> [AIUsageEntry] {
        var entries: [AIUsageEntry] = []
        let lines = content.split(whereSeparator: \.isNewline)

        for (index, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let data = trimmed.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let message = json["message"] as? [String: Any]
            guard let usage = (message?["usage"] as? [String: Any]) ?? (json["usage"] as? [String: Any]) else {
                continue
            }

            let inputTokens = intValue(usage["input_tokens"])
            let outputTokens = intValue(usage["output_tokens"])
            let cacheRead = intValue(usage["cache_read_input_tokens"])
            let cacheWrite = intValue(usage["cache_creation_input_tokens"])

            if inputTokens == 0 && outputTokens == 0 && cacheRead == 0 && cacheWrite == 0 {
                continue
            }

            let model = (message?["model"] as? String)
                ?? (json["model"] as? String)
                ?? "claude-sonnet"

            let timestamp: Date
            if let tsString = json["timestamp"] as? String, let parsed = parseISO8601Date(tsString) {
                timestamp = parsed
            } else if let tsNumber = json["timestamp"] as? Double {
                timestamp = Date(timeIntervalSince1970: tsNumber > 1_000_000_000_000 ? tsNumber / 1000.0 : tsNumber)
            } else {
                timestamp = referenceDate
            }

            let explicitCost = (json["costUSD"] as? Double) ?? (json["cost_usd"] as? Double)
            let cost = explicitCost ?? AIModelPricing.pricing(for: model).estimatedCost(
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                cacheReadTokens: cacheRead,
                cacheWriteTokens: cacheWrite
            )

            let entryID = (json["uuid"] as? String)
                ?? (message?["id"] as? String)
                ?? "claude-\(index)-\(Int(timestamp.timeIntervalSince1970))"

            entries.append(
                AIUsageEntry(
                    id: entryID,
                    provider: .claudeCode,
                    timestamp: timestamp,
                    model: model,
                    inputTokens: inputTokens,
                    outputTokens: outputTokens,
                    cacheReadTokens: cacheRead,
                    cacheWriteTokens: cacheWrite,
                    costUSD: cost
                )
            )
        }

        return entries
    }

    /// Parses Codex JSONL session logs from `~/.codex/sessions/**/*.jsonl`.
    public static func parseCodexJSONL(_ content: String, referenceDate: Date = Date()) -> [AIUsageEntry] {
        var entries: [AIUsageEntry] = []
        let lines = content.split(whereSeparator: \.isNewline)
        var currentModel = "codex"

        for (index, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let data = trimmed.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let payload = json["payload"] as? [String: Any]
            if let model = (payload?["model"] as? String) ?? (json["model"] as? String), !model.isEmpty {
                currentModel = model
            }

            let info = payload?["info"] as? [String: Any]
            let usageDict: [String: Any]? =
                (info?["last_token_usage"] as? [String: Any])
                ?? (info?["total_token_usage"] as? [String: Any])
                ?? (payload?["usage"] as? [String: Any])
                ?? (json["usage"] as? [String: Any])

            guard let usage = usageDict else { continue }

            let inputTokens = intValue(usage["input_tokens"]) != 0
                ? intValue(usage["input_tokens"])
                : intValue(usage["prompt_tokens"])
            let baseOutput = intValue(usage["output_tokens"]) != 0
                ? intValue(usage["output_tokens"])
                : intValue(usage["completion_tokens"])
            let reasoningOutput = intValue(usage["reasoning_output_tokens"])
            let outputTokens = baseOutput + reasoningOutput
            let cacheRead = intValue(usage["cached_input_tokens"])

            if inputTokens == 0 && outputTokens == 0 && cacheRead == 0 {
                continue
            }

            let timestamp: Date
            if let tsString = json["timestamp"] as? String, let parsed = parseISO8601Date(tsString) {
                timestamp = parsed
            } else if let tsNumber = json["timestamp"] as? Double {
                timestamp = Date(timeIntervalSince1970: tsNumber > 1_000_000_000_000 ? tsNumber / 1000.0 : tsNumber)
            } else {
                timestamp = referenceDate
            }

            let cost = AIModelPricing.pricing(for: currentModel).estimatedCost(
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                cacheReadTokens: cacheRead
            )

            let entryID = (json["id"] as? String) ?? "codex-\(index)-\(Int(timestamp.timeIntervalSince1970))"
            entries.append(
                AIUsageEntry(
                    id: entryID,
                    provider: .codex,
                    timestamp: timestamp,
                    model: currentModel,
                    inputTokens: inputTokens,
                    outputTokens: outputTokens,
                    cacheReadTokens: cacheRead,
                    cacheWriteTokens: 0,
                    costUSD: cost
                )
            )
        }

        return entries
    }

    /// Parses generic local JSON usage snapshots for Cursor or GitHub Copilot.
    public static func parseGenericUsageJSON(
        _ content: String,
        provider: AIProvider,
        referenceDate: Date = Date()
    ) -> [AIUsageEntry] {
        guard let data = content.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }

        var items: [[String: Any]] = []
        if let dict = raw as? [String: Any] {
            if let array = dict["entries"] as? [[String: Any]] {
                items = array
            } else if let array = dict["usage"] as? [[String: Any]] {
                items = array
            } else {
                items = [dict]
            }
        } else if let array = raw as? [[String: Any]] {
            items = array
        }

        var results: [AIUsageEntry] = []
        for (index, item) in items.enumerated() {
            let inputTokens = intValue(item["input_tokens"]) != 0
                ? intValue(item["input_tokens"])
                : intValue(item["prompt_tokens"])
            let outputTokens = intValue(item["output_tokens"]) != 0
                ? intValue(item["output_tokens"])
                : intValue(item["completion_tokens"])
            let cacheRead = intValue(item["cache_read_tokens"])

            if inputTokens == 0 && outputTokens == 0 && cacheRead == 0 {
                continue
            }

            let model = (item["model"] as? String) ?? provider.rawValue
            let timestamp: Date
            if let tsString = item["timestamp"] as? String, let parsed = parseISO8601Date(tsString) {
                timestamp = parsed
            } else {
                timestamp = referenceDate
            }

            let explicitCost = (item["costUSD"] as? Double) ?? (item["cost_usd"] as? Double)
            let cost = explicitCost ?? AIModelPricing.pricing(for: model).estimatedCost(
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                cacheReadTokens: cacheRead
            )

            results.append(
                AIUsageEntry(
                    id: (item["id"] as? String) ?? "\(provider.rawValue)-\(index)",
                    provider: provider,
                    timestamp: timestamp,
                    model: model,
                    inputTokens: inputTokens,
                    outputTokens: outputTokens,
                    cacheReadTokens: cacheRead,
                    costUSD: cost
                )
            )
        }
        return results
    }

    /// Computes rolling rate-limit window token usage, progress (0...1), and estimated reset date.
    public static func computeWindowMetrics(
        entries: [AIUsageEntry],
        windowDuration: TimeInterval,
        tokenLimit: Int,
        now: Date = Date()
    ) -> (usedTokens: Int, progress: Double, resetDate: Date?) {
        let cutoff = now.addingTimeInterval(-windowDuration)
        let inWindow = entries.filter { $0.timestamp >= cutoff && $0.timestamp <= now.addingTimeInterval(60) }
        let used = inWindow.reduce(0) { $0 + $1.totalTokens }
        let safeLimit = max(1, tokenLimit)
        let progress = min(1.0, max(0.0, Double(used) / Double(safeLimit)))
        let oldestInWindow = inWindow.map(\.timestamp).min()
        let resetDate = oldestInWindow?.addingTimeInterval(windowDuration)
        return (used, progress, resetDate)
    }

    /// Aggregates usage entries into evenly spaced rolling time buckets for mini bar charts.
    public static func buildTimeBuckets(
        entries: [AIUsageEntry],
        bucketCount: Int = 8,
        bucketHours: Int = 3,
        now: Date = Date()
    ) -> [AIUsageBucket] {
        guard bucketCount > 0, bucketHours > 0 else { return [] }
        let bucketSeconds = TimeInterval(bucketHours * 3600)
        let totalSpan = bucketSeconds * Double(bucketCount)
        let windowStart = now.addingTimeInterval(-totalSpan)

        let formatter = DateFormatter()
        formatter.dateFormat = "HH"

        var tokenTotals = Array(repeating: 0, count: bucketCount)
        var costTotals = Array(repeating: 0.0, count: bucketCount)

        for entry in entries {
            let offset = entry.timestamp.timeIntervalSince(windowStart)
            guard offset >= 0, offset <= totalSpan else { continue }
            let rawIdx = Int(offset / bucketSeconds)
            let idx = min(bucketCount - 1, max(0, rawIdx))
            tokenTotals[idx] += entry.totalTokens
            costTotals[idx] += entry.costUSD
        }

        return (0..<bucketCount).map { idx in
            let start = windowStart.addingTimeInterval(Double(idx) * bucketSeconds)
            let label = formatter.string(from: start) + "h"
            return AIUsageBucket(
                id: "bucket-\(idx)",
                label: label,
                startDate: start,
                totalTokens: tokenTotals[idx],
                costUSD: costTotals[idx]
            )
        }
    }

    public static func formatTokenCount(_ count: Int) -> String {
        let value = Double(max(0, count))
        if value >= 1_000_000 {
            return String(format: "%.1fM", value / 1_000_000.0)
        }
        if value >= 1_000 {
            return String(format: "%.1fK", value / 1_000.0)
        }
        return "\(max(0, count))"
    }

    public static func formatCost(_ usd: Double) -> String {
        if usd < 0.01 && usd > 0 {
            return String(format: "$%.4f", usd)
        }
        return String(format: "$%.2f", max(0, usd))
    }

    private static func intValue(_ raw: Any?) -> Int {
        if let intVal = raw as? Int { return intVal }
        if let doubleVal = raw as? Double { return Int(doubleVal) }
        if let stringVal = raw as? String, let parsed = Int(stringVal) { return parsed }
        return 0
    }
}

/// Tracks token counts, estimated cost, and rolling rate-limit progress across local AI coding tools.
@MainActor
public final class AIUsageTrackerService: ObservableObject {
    @Published public private(set) var summaries: [AIProviderSummary] = []
    @Published public private(set) var totalTokens24h: Int = 0
    @Published public private(set) var totalCost24h: Double = 0
    @Published public private(set) var lastUpdated: Date?
    @Published public private(set) var isRefreshing: Bool = false
    @Published public var preferences: AIProviderPreferences {
        didSet { savePreferences() }
    }

    private let secureStore: SecureStoreProtocol
    private let defaults: UserDefaults
    private let homeDirectory: URL
    private let keychainService: String
    private var pollingTask: Task<Void, Never>?

    private static let preferencesKey = "opennotchy.devai.providerPreferences"

    public init(
        secureStore: SecureStoreProtocol = KeychainStore.shared,
        defaults: UserDefaults = .standard,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        keychainService: String = KeychainStore.defaultService
    ) {
        self.secureStore = secureStore
        self.defaults = defaults
        self.homeDirectory = homeDirectory
        self.keychainService = keychainService

        if let data = defaults.data(forKey: Self.preferencesKey),
           let decoded = try? JSONDecoder().decode(AIProviderPreferences.self, from: data) {
            self.preferences = decoded
        } else {
            self.preferences = AIProviderPreferences()
        }

        self.summaries = AIProvider.allCases.map { provider in
            AIProviderSummary(
                provider: provider,
                windowTokenLimit: provider.defaultTokenBudget,
                hasAPIKey: Self.checkAPIKeyExists(store: secureStore, service: keychainService, provider: provider)
            )
        }
    }

    deinit {
        pollingTask?.cancel()
    }

    public var visibleSummaries: [AIProviderSummary] {
        let map = Dictionary(uniqueKeysWithValues: summaries.map { ($0.provider, $0) })
        return preferences.orderedProviders.compactMap { provider in
            guard preferences.isVisible(provider) else { return nil }
            return map[provider]
        }
    }

    public func startPolling(interval: TimeInterval = 30.0) {
        stopPolling()
        let safeInterval = max(5.0, interval)
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: UInt64(safeInterval * 1_000_000_000))
            }
        }
    }

    public func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    public func refresh(now: Date = Date()) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let home = homeDirectory
        let store = secureStore
        let service = keychainService

        let result = await Task.detached(priority: .utility) { () -> ([AIProviderSummary], Int, Double) in
            let claudeEntries = Self.scanDirectory(
                home.appendingPathComponent(".claude/projects", isDirectory: true),
                extensionFilter: "jsonl",
                now: now
            ).flatMap { AIUsageLogParser.parseClaudeJSONL($0, referenceDate: now) }

            let codexEntries = Self.scanDirectory(
                home.appendingPathComponent(".codex/sessions", isDirectory: true),
                extensionFilter: "jsonl",
                now: now
            ).flatMap { AIUsageLogParser.parseCodexJSONL($0, referenceDate: now) }

            let cursorEntries = Self.scanDirectory(
                home.appendingPathComponent(".cursor/usage", isDirectory: true),
                extensionFilter: "json",
                now: now
            ).flatMap { AIUsageLogParser.parseGenericUsageJSON($0, provider: .cursor, referenceDate: now) }

            let copilotEntries = Self.scanDirectory(
                home.appendingPathComponent(".config/github-copilot/usage", isDirectory: true),
                extensionFilter: "json",
                now: now
            ).flatMap { AIUsageLogParser.parseGenericUsageJSON($0, provider: .githubCopilot, referenceDate: now) }

            let grouped: [AIProvider: [AIUsageEntry]] = [
                .claudeCode: claudeEntries,
                .codex: codexEntries,
                .cursor: cursorEntries,
                .githubCopilot: copilotEntries
            ]

            let dayCutoff = now.addingTimeInterval(-86_400)
            var summaries: [AIProviderSummary] = []
            var totalTokens = 0
            var totalCost = 0.0

            for provider in AIProvider.allCases {
                let entries = grouped[provider] ?? []
                let recent24h = entries.filter { $0.timestamp >= dayCutoff }

                let inputSum = recent24h.reduce(0) { $0 + $1.inputTokens }
                let outputSum = recent24h.reduce(0) { $0 + $1.outputTokens }
                let cacheSum = recent24h.reduce(0) { $0 + $1.cacheReadTokens + $1.cacheWriteTokens }
                let tokenSum = recent24h.reduce(0) { $0 + $1.totalTokens }
                let costSum = recent24h.reduce(0.0) { $0 + $1.costUSD }

                totalTokens += tokenSum
                totalCost += costSum

                let windowMetrics = AIUsageLogParser.computeWindowMetrics(
                    entries: entries,
                    windowDuration: provider.defaultWindowHours * 3600.0,
                    tokenLimit: provider.defaultTokenBudget,
                    now: now
                )

                let buckets = AIUsageLogParser.buildTimeBuckets(entries: recent24h, bucketCount: 8, bucketHours: 3, now: now)
                let hasKey = Self.checkAPIKeyExists(store: store, service: service, provider: provider)

                summaries.append(
                    AIProviderSummary(
                        provider: provider,
                        totalInputTokens: inputSum,
                        totalOutputTokens: outputSum,
                        totalCacheTokens: cacheSum,
                        totalTokens: tokenSum,
                        estimatedCostUSD: costSum,
                        windowTokensUsed: windowMetrics.usedTokens,
                        windowTokenLimit: provider.defaultTokenBudget,
                        windowProgress: windowMetrics.progress,
                        windowResetDate: windowMetrics.resetDate,
                        entryCount: recent24h.count,
                        lastActivity: entries.map(\.timestamp).max(),
                        hasAPIKey: hasKey,
                        buckets: buckets
                    )
                )
            }

            return (summaries, totalTokens, totalCost)
        }.value

        self.summaries = result.0
        self.totalTokens24h = result.1
        self.totalCost24h = result.2
        self.lastUpdated = now
    }

    public func saveAPIKey(_ key: String, for provider: AIProvider) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteAPIKey(for: provider)
            return
        }
        try secureStore.saveString(trimmed, service: keychainService, account: provider.keychainAccount)
        updateAPIKeyFlag(for: provider, hasKey: true)
    }

    public func loadAPIKey(for provider: AIProvider) throws -> String? {
        try secureStore.loadString(service: keychainService, account: provider.keychainAccount)
    }

    public func deleteAPIKey(for provider: AIProvider) throws {
        try secureStore.delete(service: keychainService, account: provider.keychainAccount)
        updateAPIKeyFlag(for: provider, hasKey: false)
    }

    public func hasAPIKey(for provider: AIProvider) -> Bool {
        Self.checkAPIKeyExists(store: secureStore, service: keychainService, provider: provider)
    }

    public func setProviderVisible(_ provider: AIProvider, visible: Bool) {
        if visible {
            preferences.hiddenProviders.remove(provider)
        } else {
            preferences.hiddenProviders.insert(provider)
        }
    }

    public func moveProvider(_ provider: AIProvider, offset: Int) {
        guard let currentIndex = preferences.orderedProviders.firstIndex(of: provider) else { return }
        let targetIndex = max(0, min(preferences.orderedProviders.count - 1, currentIndex + offset))
        guard targetIndex != currentIndex else { return }
        var updated = preferences.orderedProviders
        let item = updated.remove(at: currentIndex)
        updated.insert(item, at: targetIndex)
        preferences.orderedProviders = updated
    }

    private func updateAPIKeyFlag(for provider: AIProvider, hasKey: Bool) {
        if let idx = summaries.firstIndex(where: { $0.provider == provider }) {
            let old = summaries[idx]
            summaries[idx] = AIProviderSummary(
                provider: old.provider,
                totalInputTokens: old.totalInputTokens,
                totalOutputTokens: old.totalOutputTokens,
                totalCacheTokens: old.totalCacheTokens,
                totalTokens: old.totalTokens,
                estimatedCostUSD: old.estimatedCostUSD,
                windowTokensUsed: old.windowTokensUsed,
                windowTokenLimit: old.windowTokenLimit,
                windowProgress: old.windowProgress,
                windowResetDate: old.windowResetDate,
                entryCount: old.entryCount,
                lastActivity: old.lastActivity,
                hasAPIKey: hasKey,
                buckets: old.buckets
            )
        }
    }

    private func savePreferences() {
        if let encoded = try? JSONEncoder().encode(preferences) {
            defaults.set(encoded, forKey: Self.preferencesKey)
        }
    }

    nonisolated private static func checkAPIKeyExists(
        store: SecureStoreProtocol,
        service: String,
        provider: AIProvider
    ) -> Bool {
        guard let value = try? store.loadString(service: service, account: provider.keychainAccount) else {
            return false
        }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    nonisolated private static func scanDirectory(
        _ directory: URL,
        extensionFilter: String,
        now: Date
    ) -> [String] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return [] }
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let recentCutoff = now.addingTimeInterval(-7 * 86_400)
        var contents: [String] = []
        let maxFileBytes = 8 * 1024 * 1024

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == extensionFilter else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  values.isRegularFile == true else {
                continue
            }
            if let modified = values.contentModificationDate, modified < recentCutoff {
                continue
            }
            if let size = values.fileSize, size > maxFileBytes {
                continue
            }
            if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                contents.append(text)
            }
        }

        return contents
    }
}
