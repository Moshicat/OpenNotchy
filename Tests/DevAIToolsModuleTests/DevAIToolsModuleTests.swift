import XCTest
@testable import DevAIToolsModule
import OpenNotchyCore

final class DevAIToolsModuleTests: XCTestCase {

    // MARK: - AI Usage Log Parsing & Cost Calculation

    func testParseClaudeJSONLAndCostCalculation() {
        let jsonl = """
        {"uuid":"evt-1","timestamp":"2026-12-15T10:00:00.000Z","message":{"model":"claude-3-7-sonnet-20250219","usage":{"input_tokens":10000,"output_tokens":2000,"cache_read_input_tokens":5000,"cache_creation_input_tokens":1000}}}
        not valid json line
        {"uuid":"evt-2","timestamp":"2026-12-15T11:30:00Z","model":"claude-3-opus","usage":{"input_tokens":1000,"output_tokens":500},"costUSD":0.0525}
        {"uuid":"evt-empty","timestamp":"2026-12-15T12:00:00Z","usage":{"input_tokens":0,"output_tokens":0}}
        """

        let entries = AIUsageLogParser.parseClaudeJSONL(jsonl)
        XCTAssertEqual(entries.count, 2)

        let first = entries[0]
        XCTAssertEqual(first.id, "evt-1")
        XCTAssertEqual(first.provider, .claudeCode)
        XCTAssertEqual(first.model, "claude-3-7-sonnet-20250219")
        XCTAssertEqual(first.inputTokens, 10_000)
        XCTAssertEqual(first.outputTokens, 2_000)
        XCTAssertEqual(first.cacheReadTokens, 5_000)
        XCTAssertEqual(first.cacheWriteTokens, 1_000)
        XCTAssertEqual(first.totalTokens, 18_000)
        // Sonnet pricing: 10k*3/1M + 2k*15/1M + 5k*0.3/1M + 1k*3.75/1M = 0.03 + 0.03 + 0.0015 + 0.00375 = 0.06525
        XCTAssertEqual(first.costUSD, 0.06525, accuracy: 0.00001)

        let second = entries[1]
        XCTAssertEqual(second.id, "evt-2")
        XCTAssertEqual(second.costUSD, 0.0525, accuracy: 0.00001)
    }

    func testParseCodexJSONLAndCostCalculation() {
        let jsonl = """
        {"timestamp":"2026-12-15T09:00:00Z","type":"session_meta","payload":{"model":"o4-mini"}}
        {"id":"cx-1","timestamp":"2026-12-15T09:05:00Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":20000,"output_tokens":3000,"reasoning_output_tokens":1000,"cached_input_tokens":4000}}}}
        {"id":"cx-2","timestamp":"2026-12-15T09:10:00Z","model":"gpt-5-codex","usage":{"prompt_tokens":5000,"completion_tokens":1000}}
        """

        let entries = AIUsageLogParser.parseCodexJSONL(jsonl)
        XCTAssertEqual(entries.count, 2)

        let first = entries[0]
        XCTAssertEqual(first.id, "cx-1")
        XCTAssertEqual(first.provider, .codex)
        XCTAssertEqual(first.model, "o4-mini")
        XCTAssertEqual(first.inputTokens, 20_000)
        XCTAssertEqual(first.outputTokens, 4_000)
        XCTAssertEqual(first.cacheReadTokens, 4_000)
        // o4-mini pricing: 20k*1.1/1M + 4k*4.4/1M + 4k*0.275/1M = 0.022 + 0.0176 + 0.0011 = 0.0407
        XCTAssertEqual(first.costUSD, 0.0407, accuracy: 0.00001)

        let second = entries[1]
        XCTAssertEqual(second.model, "gpt-5-codex")
        XCTAssertEqual(second.inputTokens, 5_000)
        XCTAssertEqual(second.outputTokens, 1_000)
        XCTAssertEqual(second.costUSD, 0.018, accuracy: 0.00001)
    }

    func testRollingWindowAndBucketsAndFormatting() {
        let now = Date(timeIntervalSince1970: 1_765_800_000)
        let recent = AIUsageEntry(
            id: "1",
            provider: .claudeCode,
            timestamp: now.addingTimeInterval(-3600),
            model: "claude-sonnet",
            inputTokens: 400_000,
            outputTokens: 100_000,
            costUSD: 2.7
        )
        let expired = AIUsageEntry(
            id: "2",
            provider: .claudeCode,
            timestamp: now.addingTimeInterval(-6 * 3600),
            model: "claude-sonnet",
            inputTokens: 900_000,
            outputTokens: 100_000,
            costUSD: 4.2
        )

        let metrics = AIUsageLogParser.computeWindowMetrics(
            entries: [recent, expired],
            windowDuration: 5 * 3600,
            tokenLimit: 1_000_000,
            now: now
        )
        XCTAssertEqual(metrics.usedTokens, 500_000)
        XCTAssertEqual(metrics.progress, 0.5, accuracy: 0.0001)
        XCTAssertEqual(metrics.resetDate, recent.timestamp.addingTimeInterval(5 * 3600))

        let buckets = AIUsageLogParser.buildTimeBuckets(
            entries: [recent, expired],
            bucketCount: 8,
            bucketHours: 3,
            now: now
        )
        XCTAssertEqual(buckets.count, 8)
        XCTAssertEqual(buckets.reduce(0) { $0 + $1.totalTokens }, 1_500_000)

        XCTAssertEqual(AIUsageLogParser.formatTokenCount(850), "850")
        XCTAssertEqual(AIUsageLogParser.formatTokenCount(12_400), "12.4K")
        XCTAssertEqual(AIUsageLogParser.formatTokenCount(2_500_000), "2.5M")
        XCTAssertEqual(AIUsageLogParser.formatCost(1.5), "$1.50")
        XCTAssertEqual(AIUsageLogParser.formatCost(0.0042), "$0.0042")
    }

    @MainActor
    func testAIUsageTrackerServiceAPIKeysPreferencesAndDirectoryScan() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("opennotchy-devai-\(UUID().uuidString)", isDirectory: true)
        let claudeDir = tempDir.appendingPathComponent(".claude/projects/demo", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = Date()
        let iso = ISO8601DateFormatter()
        let logLine = """
        {"uuid":"u1","timestamp":"\(iso.string(from: now.addingTimeInterval(-600)))","message":{"model":"claude-sonnet","usage":{"input_tokens":5000,"output_tokens":1000}}}
        """
        try logLine.write(to: claudeDir.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)

        let store = InMemorySecureStore()
        let suiteName = "dev.opennotchy.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = AIUsageTrackerService(
            secureStore: store,
            defaults: defaults,
            homeDirectory: tempDir
        )

        try service.saveAPIKey("sk-test-123", for: .claudeCode)
        XCTAssertTrue(service.hasAPIKey(for: .claudeCode))
        XCTAssertEqual(try service.loadAPIKey(for: .claudeCode), "sk-test-123")

        service.setProviderVisible(.githubCopilot, visible: false)
        service.moveProvider(.codex, offset: -1)
        XCTAssertEqual(service.preferences.orderedProviders.first, .codex)
        XCTAssertFalse(service.visibleSummaries.contains { $0.provider == .githubCopilot })

        await service.refresh(now: now)
        XCTAssertEqual(service.totalTokens24h, 6_000)
        XCTAssertGreaterThan(service.totalCost24h, 0)

        try service.deleteAPIKey(for: .claudeCode)
        XCTAssertFalse(service.hasAPIKey(for: .claudeCode))
    }

    // MARK: - Terminal ANSI Stripping & lsof Port Parsing

    func testStripANSISequences() {
        let raw = "\u{001B}[32mPASS\u{001B}[0m \u{001B}[1;34mDevAIToolsModuleTests\u{001B}[0m\r\n\u{001B}]0;title\u{0007}Done"
        let clean = TerminalParser.stripANSI(raw)
        XCTAssertEqual(clean, "PASS DevAIToolsModuleTests\nDone")
    }

    func testParseLsofOutput() {
        let lsofSample = """
        COMMAND     PID   USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
        node      12345  dev     23u  IPv4 0x1234567890abcdef      0t0  TCP 127.0.0.1:3000 (LISTEN)
        node      12345  dev     24u  IPv4 0x1234567890abcdef      0t0  TCP 127.0.0.1:3000 (LISTEN)
        My\\x20App  412  dev     10u  IPv6 0xabcdef1234567890      0t0  TCP *:5000 (LISTEN)
        python3    8821  dev      4u  IPv6 0x1111222233334444      0t0  TCP [::1]:8000 (LISTEN)
        postgres    900  dev      6u  IPv4 0x9999999999999999      0t0  TCP 127.0.0.1:5432 (LISTEN)
        """

        let ports = TerminalParser.parseLsofOutput(lsofSample)
        XCTAssertEqual(ports.count, 4)

        // Sorted ascending by port
        XCTAssertEqual(ports.map(\.port), [3000, 5000, 5432, 8000])
        XCTAssertEqual(ports[0].command, "node")
        XCTAssertEqual(ports[0].pid, 12345)
        XCTAssertEqual(ports[0].address, "127.0.0.1")

        XCTAssertEqual(ports[1].command, "My App")
        XCTAssertEqual(ports[1].address, "*")

        XCTAssertEqual(ports[3].command, "python3")
        XCTAssertEqual(ports[3].address, "[::1]")
    }

    // MARK: - Agent Approvals HTTP Parsing & Service Flow

    func testApprovalHTTPCodecRequestAndPayloadParsing() throws {
        let jsonBody = """
        {"id":"req-42","agent":"Claude Code","tool":"Bash","command":"rm -rf dist","summary":"Remove dist folder"}
        """
        let bodyData = Data(jsonBody.utf8)
        let rawHTTP = "POST /approve HTTP/1.1\r\nHost: 127.0.0.1:47291\r\nContent-Type: application/json\r\nContent-Length: \(bodyData.count)\r\n\r\n" + jsonBody

        let parsed = ApprovalHTTPCodec.parseRequest(from: Data(rawHTTP.utf8))
        guard case .complete(let request) = parsed else {
            return XCTFail("Expected complete HTTP request")
        }

        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/approve")
        XCTAssertEqual(request.headers["content-type"], "application/json")

        let payload = try ApprovalHTTPCodec.decodeApprovalPayload(from: request.body)
        XCTAssertEqual(payload.id, "req-42")
        XCTAssertEqual(payload.agent, "Claude Code")
        XCTAssertEqual(payload.tool, "Bash")
        XCTAssertEqual(payload.command, "rm -rf dist")
        XCTAssertEqual(payload.summary, "Remove dist folder")

        // Partial body must report .incomplete
        let truncated = Data(rawHTTP.utf8).prefix(rawHTTP.utf8.count - 5)
        XCTAssertEqual(ApprovalHTTPCodec.parseRequest(from: Data(truncated)), .incomplete)

        // Decision response formatting
        let decisionData = ApprovalHTTPCodec.buildDecisionResponse(id: "req-42", decision: .approved)
        let decisionText = String(data: decisionData, encoding: .utf8) ?? ""
        XCTAssertTrue(decisionText.hasPrefix("HTTP/1.1 200 OK"))
        XCTAssertTrue(decisionText.contains("\"approved\":true"))
        XCTAssertTrue(decisionText.contains("\"decision\":\"approved\""))
    }

    @MainActor
    func testAgentApprovalsServiceApproveAndDenyFlow() {
        let islandState = IslandState()
        let service = AgentApprovalsService(islandState: islandState, port: 47291)

        service.enqueueMockApproval(
            agent: "Codex",
            tool: "Shell",
            command: "git push",
            summary: "Push branch to origin"
        )

        XCTAssertEqual(service.pendingCount, 1)
        XCTAssertEqual(islandState.activeHUD?.kind, .agentApproval)
        XCTAssertEqual(islandState.liveActivities.first?.id, AgentApprovalsService.liveActivityID)

        let id = service.pendingApprovals[0].id
        service.approve(id: id)

        XCTAssertEqual(service.pendingCount, 0)
        XCTAssertEqual(service.recentHistory.count, 1)
        XCTAssertEqual(service.recentHistory.first?.decision, .approved)
        XCTAssertTrue(islandState.liveActivities.isEmpty)
    }

    // MARK: - System Stats Formatting & Calculations

    func testSystemStatsFormatter() {
        XCTAssertEqual(SystemStatsFormatter.formatBytes(512), "512 B")
        XCTAssertEqual(SystemStatsFormatter.formatBytes(2048), "2 KB")
        XCTAssertEqual(SystemStatsFormatter.formatBytes(256 * 1_048_576), "256 MB")
        XCTAssertEqual(SystemStatsFormatter.formatBytes(16 * 1_073_741_824), "16.0 GB")

        XCTAssertEqual(SystemStatsFormatter.formatRate(500), "500 B/s")
        XCTAssertEqual(SystemStatsFormatter.formatRate(150 * 1024), "150 KB/s")
        XCTAssertEqual(SystemStatsFormatter.formatRate(2.5 * 1_048_576), "2.5 MB/s")

        XCTAssertEqual(SystemStatsFormatter.formatPercent(42.4), "42%")
        XCTAssertEqual(SystemStatsFormatter.formatPercent(120), "100%")
        XCTAssertEqual(SystemStatsFormatter.formatPercent(-5), "0%")

        let prev = CPUTicksSample(user: 100, system: 50, idle: 350, nice: 0)
        let curr = CPUTicksSample(user: 130, system: 70, idle: 400, nice: 0)
        // Busy delta = 30 + 20 = 50, Total delta = 50 + 50 = 100 -> 50%
        XCTAssertEqual(SystemStatsFormatter.computeCPUPercent(previous: prev, current: curr), 50.0, accuracy: 0.01)

        // Wraparound safety
        let wrapPrev = CPUTicksSample(user: UInt32.max - 10, system: 0, idle: 0, nice: 0)
        let wrapCurr = CPUTicksSample(user: 9, system: 0, idle: 20, nice: 0)
        // User delta = 20, Idle delta = 20 -> 50%
        XCTAssertEqual(SystemStatsFormatter.computeCPUPercent(previous: wrapPrev, current: wrapCurr), 50.0, accuracy: 0.01)

        XCTAssertEqual(SystemStatsFormatter.computeMemoryPressure(usedBytes: 8, totalBytes: 16), .nominal)
        XCTAssertEqual(SystemStatsFormatter.computeMemoryPressure(usedBytes: 12, totalBytes: 16), .warning)
        XCTAssertEqual(SystemStatsFormatter.computeMemoryPressure(usedBytes: 15, totalBytes: 16), .critical)
    }
}
