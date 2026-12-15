import SwiftUI
import AppKit
import OpenNotchyCore

/// Sub-tabs inside the Dev & AI Tools notch dashboard.
public enum DevAIToolsSubTab: String, CaseIterable, Identifiable, Sendable {
    case aiUsage
    case approvals
    case terminal
    case systemStats

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .aiUsage: return "AI Usage"
        case .approvals: return "Approvals"
        case .terminal: return "Terminal"
        case .systemStats: return "System"
        }
    }

    public var systemImage: String {
        switch self {
        case .aiUsage: return "sparkles"
        case .approvals: return "checkmark.shield"
        case .terminal: return "terminal"
        case .systemStats: return "cpu"
        }
    }
}

/// Compact SwiftUI bar chart for rolling AI token usage buckets.
public struct MiniTokenUsageBarChart: View {
    public let buckets: [AIUsageBucket]
    public let accentColor: Color

    public init(buckets: [AIUsageBucket], accentColor: Color = NotchTheme.accentBlue) {
        self.buckets = buckets
        self.accentColor = accentColor
    }

    public var body: some View {
        let maxTokens = max(1, buckets.map(\.totalTokens).max() ?? 1)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(buckets) { bucket in
                let ratio = CGFloat(bucket.totalTokens) / CGFloat(maxTokens)
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(bucket.totalTokens > 0 ? accentColor.opacity(0.85) : NotchTheme.glassHighlight)
                        .frame(height: max(3, ratio * 26))
                    Text(bucket.label)
                        .font(.system(size: 8, weight: .medium, design: .monospaced))
                        .foregroundColor(NotchTheme.tertiaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 38, alignment: .bottom)
    }
}

/// Compact rolling sparkline for real-time system telemetry.
public struct SystemSparklineView: View {
    public let values: [Double]
    public let lineColor: Color
    public let maxScale: Double?

    public init(values: [Double], lineColor: Color, maxScale: Double? = nil) {
        self.values = values
        self.lineColor = lineColor
        self.maxScale = maxScale
    }

    public var body: some View {
        GeometryReader { geo in
            let points = normalizedPoints(in: geo.size)
            ZStack {
                if points.count >= 2 {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: geo.size.height))
                        for point in points {
                            path.addLine(to: point)
                        }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [lineColor.opacity(0.32), lineColor.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Path { path in
                        path.move(to: points[0])
                        for point in points.dropFirst() {
                            path.addLine(to: point)
                        }
                    }
                    .stroke(lineColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                } else {
                    Rectangle()
                        .fill(NotchTheme.glassHighlight)
                        .frame(height: 1)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .frame(height: 28)
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        guard values.count >= 2, size.width > 0, size.height > 0 else { return [] }
        let peak = max(maxScale ?? (values.max() ?? 1.0), 1.0)
        let stepX = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { idx, val in
            let clamped = min(peak, max(0, val))
            let ratio = CGFloat(clamped / peak)
            let x = CGFloat(idx) * stepX
            let y = size.height - (ratio * (size.height - 2)) - 1
            return CGPoint(x: x, y: y)
        }
    }
}

/// Unified SwiftUI dashboard for the Dev & AI Tools tab inside OpenNotchy.
public struct DevAIToolsDashboardView: View {
    @ObservedObject public var aiUsage: AIUsageTrackerService
    @ObservedObject public var approvals: AgentApprovalsService
    @ObservedObject public var terminal: NotchTerminalService
    @ObservedObject public var systemStats: SystemStatsService

    @State private var selectedSubTab: DevAIToolsSubTab
    @State private var showProviderConfig: Bool = false
    @State private var apiKeyDrafts: [AIProvider: String] = [:]
    @State private var copiedCurlNotice: Bool = false

    public init(
        aiUsage: AIUsageTrackerService,
        approvals: AgentApprovalsService,
        terminal: NotchTerminalService,
        systemStats: SystemStatsService,
        initialSubTab: DevAIToolsSubTab = .aiUsage
    ) {
        self.aiUsage = aiUsage
        self.approvals = approvals
        self.terminal = terminal
        self.systemStats = systemStats
        _selectedSubTab = State(initialValue: initialSubTab)
    }

    public var body: some View {
        VStack(spacing: 10) {
            subTabBar

            Group {
                switch selectedSubTab {
                case .aiUsage:
                    aiUsageSection
                case .approvals:
                    approvalsSection
                case .terminal:
                    terminalAndPortsSection
                case .systemStats:
                    systemStatsSection
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .foregroundColor(NotchTheme.primaryText)
        .onAppear {
            Task {
                await aiUsage.refresh()
                await terminal.refreshPorts()
            }
            if !systemStats.isMonitoring {
                systemStats.sampleNow()
            }
        }
    }

    // MARK: - Sub-Tab Bar

    private var subTabBar: some View {
        HStack(spacing: 6) {
            ForEach(DevAIToolsSubTab.allCases) { tab in
                let isSelected = selectedSubTab == tab
                Button {
                    withAnimation(NotchTheme.quickSpring) {
                        selectedSubTab = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 11, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 11, weight: .semibold))
                        if tab == .approvals && approvals.pendingCount > 0 {
                            Text("\(approvals.pendingCount)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(NotchTheme.accentRed))
                        }
                    }
                    .foregroundColor(isSelected ? NotchTheme.primaryText : NotchTheme.secondaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(isSelected ? NotchTheme.cardSurfaceHover : Color.clear)
                            .overlay(
                                Capsule()
                                    .stroke(isSelected ? NotchTheme.glassBorder : Color.clear, lineWidth: 0.75)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 1. AI Usage Section

    private var aiUsageSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("24h Usage")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(NotchTheme.secondaryText)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(AIUsageLogParser.formatTokenCount(aiUsage.totalTokens24h) + " tok")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                        Text(AIUsageLogParser.formatCost(aiUsage.totalCost24h))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(NotchTheme.accentGreen)
                    }
                }
                Spacer()
                Button {
                    withAnimation(NotchTheme.quickSpring) {
                        showProviderConfig.toggle()
                    }
                } label: {
                    Image(systemName: showProviderConfig ? "xmark.circle.fill" : "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(NotchTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .help("Configure providers & API keys")

                Button {
                    Task { await aiUsage.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(NotchTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .disabled(aiUsage.isRefreshing)
                .help("Refresh usage logs")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .notchGlassCard(cornerRadius: 12)

            if showProviderConfig {
                providerConfigPanel
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(aiUsage.visibleSummaries) { summary in
                            providerCard(summary)
                        }
                    }
                }
            }
        }
    }

    private func providerCard(_ summary: AIProviderSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: summary.provider.systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(summary.provider.accentColor)
                Text(summary.provider.displayName)
                    .font(.system(size: 12, weight: .semibold))
                if summary.hasAPIKey {
                    Image(systemName: "key.fill")
                        .font(.system(size: 9))
                        .foregroundColor(NotchTheme.accentGreen)
                }
                Spacer()
                Text(AIUsageLogParser.formatTokenCount(summary.totalTokens))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                Text(AIUsageLogParser.formatCost(summary.estimatedCostUSD))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(NotchTheme.secondaryText)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("\(Int(summary.provider.defaultWindowHours))h window")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(NotchTheme.tertiaryText)
                    Spacer()
                    Text("\(Int(summary.windowProgress * 100))% of \(AIUsageLogParser.formatTokenCount(summary.windowTokenLimit))")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(NotchTheme.secondaryText)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(NotchTheme.glassHighlight)
                        Capsule()
                            .fill(summary.windowProgress > 0.85 ? NotchTheme.accentRed : summary.provider.accentColor)
                            .frame(width: max(4, geo.size.width * CGFloat(summary.windowProgress)))
                    }
                }
                .frame(height: 5)
            }

            if !summary.buckets.isEmpty {
                MiniTokenUsageBarChart(
                    buckets: summary.buckets,
                    accentColor: summary.provider.accentColor
                )
            }
        }
        .padding(10)
        .notchGlassCard(cornerRadius: 12)
    }

    private var providerConfigPanel: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                ForEach(aiUsage.preferences.orderedProviders) { provider in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Toggle(isOn: Binding(
                                get: { aiUsage.preferences.isVisible(provider) },
                                set: { aiUsage.setProviderVisible(provider, visible: $0) }
                            )) {
                                Text(provider.displayName)
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .toggleStyle(.checkbox)

                            Spacer()

                            Button {
                                aiUsage.moveProvider(provider, offset: -1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .buttonStyle(.plain)

                            Button {
                                aiUsage.moveProvider(provider, offset: 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                        }

                        HStack(spacing: 6) {
                            SecureField(
                                aiUsage.hasAPIKey(for: provider) ? "API key stored in Keychain" : "Optional API key",
                                text: Binding(
                                    get: { apiKeyDrafts[provider] ?? "" },
                                    set: { apiKeyDrafts[provider] = $0 }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 10))

                            Button("Save") {
                                let draft = apiKeyDrafts[provider] ?? ""
                                try? aiUsage.saveAPIKey(draft, for: provider)
                                apiKeyDrafts[provider] = ""
                            }
                            .font(.system(size: 10, weight: .semibold))
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)

                            if aiUsage.hasAPIKey(for: provider) {
                                Button("Clear") {
                                    try? aiUsage.deleteAPIKey(for: provider)
                                }
                                .font(.system(size: 10))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                    .padding(8)
                    .notchGlassCard(cornerRadius: 10)
                }
            }
        }
    }

    // MARK: - 2. Agent Approvals Section

    private var approvalsSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(approvals.isListening ? NotchTheme.accentGreen : NotchTheme.accentRed)
                    .frame(width: 7, height: 7)
                Text("127.0.0.1:\(approvals.activePort)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                Spacer()
                Button(approvals.isListening ? "Stop" : "Start") {
                    if approvals.isListening {
                        approvals.stopServer()
                    } else {
                        approvals.startServer()
                    }
                }
                .font(.system(size: 10, weight: .semibold))
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("Test") {
                    approvals.enqueueMockApproval()
                }
                .font(.system(size: 10, weight: .semibold))
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button(copiedCurlNotice ? "Copied" : "Copy curl") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(approvals.curlHookExample, forType: .string)
                    copiedCurlNotice = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copiedCurlNotice = false
                    }
                }
                .font(.system(size: 10, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .notchGlassCard(cornerRadius: 12)

            if let error = approvals.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundColor(NotchTheme.accentRed)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    if approvals.pendingApprovals.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.shield")
                                    .foregroundColor(NotchTheme.accentGreen)
                                Text("No pending approvals")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text(approvals.curlHookExample)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundColor(NotchTheme.secondaryText)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .notchGlassCard(cornerRadius: 12)
                    } else {
                        ForEach(approvals.pendingApprovals) { item in
                            pendingApprovalCard(item)
                        }
                    }

                    if !approvals.recentHistory.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Recent Decisions")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(NotchTheme.secondaryText)
                                Spacer()
                                Button("Clear") {
                                    approvals.clearHistory()
                                }
                                .font(.system(size: 9))
                                .foregroundColor(NotchTheme.tertiaryText)
                                .buttonStyle(.plain)
                            }
                            ForEach(approvals.recentHistory.prefix(5)) { resolved in
                                HStack(spacing: 6) {
                                    Image(systemName: resolved.decision == .approved ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .font(.system(size: 10))
                                        .foregroundColor(resolved.decision == .approved ? NotchTheme.accentGreen : NotchTheme.accentRed)
                                    Text(resolved.agent)
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(resolved.summary)
                                        .font(.system(size: 10))
                                        .foregroundColor(NotchTheme.secondaryText)
                                        .lineLimit(1)
                                    Spacer()
                                }
                            }
                        }
                        .padding(10)
                        .notchGlassCard(cornerRadius: 12)
                    }
                }
            }
        }
    }

    private func pendingApprovalCard(_ item: PendingApproval) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.agent)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(NotchTheme.accentOrange)
                Text(item.tool)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(NotchTheme.glassHighlight))
                Spacer()
            }

            Text(item.summary)
                .font(.system(size: 11, weight: .medium))

            if !item.command.isEmpty {
                Text(item.command)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(NotchTheme.secondaryText)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.black.opacity(0.35))
                    )
                    .textSelection(.enabled)
            }

            HStack(spacing: 8) {
                Button {
                    approvals.deny(id: item.id)
                } label: {
                    Label("Deny", systemImage: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(NotchTheme.accentRed.opacity(0.22))
                        )
                        .foregroundColor(NotchTheme.accentRed)
                }
                .buttonStyle(.plain)

                Button {
                    approvals.approve(id: item.id)
                } label: {
                    Label("Approve", systemImage: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(NotchTheme.accentGreen.opacity(0.24))
                        )
                        .foregroundColor(NotchTheme.accentGreen)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .notchGlassCard(cornerRadius: 12)
    }

    // MARK: - 3. Terminal & Ports Section

    private var terminalAndPortsSection: some View {
        VStack(spacing: 8) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Text("$")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(NotchTheme.accentGreen)
                    TextField("Run zsh command...", text: $terminal.commandInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .onSubmit {
                            Task { await terminal.runCommand() }
                        }

                    Button {
                        terminal.navigateHistoryUp()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 10))
                            .foregroundColor(NotchTheme.secondaryText)
                    }
                    .buttonStyle(.plain)

                    Button {
                        terminal.navigateHistoryDown()
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 10))
                            .foregroundColor(NotchTheme.secondaryText)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await terminal.runCommand() }
                    } label: {
                        Image(systemName: terminal.isRunningCommand ? "hourglass" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(NotchTheme.accentBlue)
                    }
                    .buttonStyle(.plain)
                    .disabled(terminal.isRunningCommand)

                    if !terminal.entries.isEmpty {
                        Button {
                            terminal.clearOutput()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10))
                                .foregroundColor(NotchTheme.tertiaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !terminal.entries.isEmpty {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(terminal.entries) { entry in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text("$ \(entry.command)")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .foregroundColor(NotchTheme.accentBlue)
                                        Spacer()
                                        Text(entry.succeeded ? "0" : "\(entry.exitCode)")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundColor(entry.succeeded ? NotchTheme.accentGreen : NotchTheme.accentRed)
                                        Text("\(entry.durationMs)ms")
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundColor(NotchTheme.tertiaryText)
                                    }
                                    Text(entry.output)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(NotchTheme.secondaryText)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 110)
                }
            }
            .padding(10)
            .notchGlassCard(cornerRadius: 12)

            // Busy Port Finder & Killer
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Listening TCP Ports (\(terminal.listeningPorts.count))", systemImage: "network")
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Button {
                        Task { await terminal.refreshPorts() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                            .foregroundColor(NotchTheme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .disabled(terminal.isLoadingPorts)
                }

                if let portError = terminal.portError, !portError.isEmpty {
                    Text(portError)
                        .font(.system(size: 10))
                        .foregroundColor(NotchTheme.accentRed)
                }

                if terminal.listeningPorts.isEmpty {
                    Text("No listening TCP ports found.")
                        .font(.system(size: 10))
                        .foregroundColor(NotchTheme.tertiaryText)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(terminal.listeningPorts) { port in
                                HStack(spacing: 6) {
                                    Text(":\(port.port)")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundColor(NotchTheme.accentOrange)
                                        .frame(width: 48, alignment: .leading)
                                    Text(port.command)
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                    Text("PID \(port.pid)")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundColor(NotchTheme.tertiaryText)
                                    Spacer()
                                    Button {
                                        Task { await terminal.killPort(port) }
                                    } label: {
                                        Text("Kill")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundColor(NotchTheme.accentRed)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(
                                                Capsule().fill(NotchTheme.accentRed.opacity(0.18))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .padding(10)
            .notchGlassCard(cornerRadius: 12)
        }
    }

    // MARK: - 4. System Stats Section

    private var systemStatsSection: some View {
        let snap = systemStats.current
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

        return VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 8) {
                // CPU Tile
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("CPU", systemImage: "cpu")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(NotchTheme.secondaryText)
                        Spacer()
                        Text(SystemStatsFormatter.formatPercent(snap.cpuUsagePercent))
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundColor(NotchTheme.accentBlue)
                    }
                    SystemSparklineView(
                        values: systemStats.cpuHistory,
                        lineColor: NotchTheme.accentBlue,
                        maxScale: 100
                    )
                }
                .padding(10)
                .notchGlassCard(cornerRadius: 12)

                // Memory Tile
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Memory", systemImage: "memorychip")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(NotchTheme.secondaryText)
                        Spacer()
                        Text(snap.memoryPressure.label)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(snap.memoryPressure.color)
                    }
                    Text("\(SystemStatsFormatter.formatBytes(snap.memoryUsedBytes)) / \(SystemStatsFormatter.formatBytes(snap.memoryTotalBytes))")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    SystemSparklineView(
                        values: systemStats.memoryHistory,
                        lineColor: snap.memoryPressure.color,
                        maxScale: 100
                    )
                }
                .padding(10)
                .notchGlassCard(cornerRadius: 12)

                // Network Tile
                VStack(alignment: .leading, spacing: 6) {
                    Label("Network", systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(NotchTheme.secondaryText)
                    HStack(spacing: 8) {
                        Text("↓ \(SystemStatsFormatter.formatRate(snap.networkRxBytesPerSec))")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(NotchTheme.accentGreen)
                        Text("↑ \(SystemStatsFormatter.formatRate(snap.networkTxBytesPerSec))")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(NotchTheme.accentPurple)
                    }
                    SystemSparklineView(
                        values: systemStats.networkRxHistory,
                        lineColor: NotchTheme.accentGreen
                    )
                }
                .padding(10)
                .notchGlassCard(cornerRadius: 12)

                // Thermal Tile
                VStack(alignment: .leading, spacing: 8) {
                    Label("Thermal", systemImage: "thermometer.medium")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(NotchTheme.secondaryText)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(snap.thermalLevel.color)
                            .frame(width: 8, height: 8)
                        Text(snap.thermalLevel.label)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(snap.thermalLevel.color)
                    }
                    Spacer(minLength: 0)
                    HStack {
                        Button(systemStats.isMonitoring ? "Pause" : "Live") {
                            if systemStats.isMonitoring {
                                systemStats.stopMonitoring()
                            } else {
                                systemStats.startMonitoring()
                            }
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("Sample") {
                            systemStats.sampleNow()
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .padding(10)
                .notchGlassCard(cornerRadius: 12)
            }
        }
    }
}
