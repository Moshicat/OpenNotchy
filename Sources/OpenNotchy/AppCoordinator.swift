import SwiftUI
import AppKit
import OpenNotchyCore
import IslandShell
import MediaAudioModule
import ProductivityModule
import DevAIToolsModule
import FaceUnlockModule

@MainActor
final class AppCoordinator: ObservableObject {
    let islandState: IslandState
    let settingsStore: SettingsStore
    let systemHUDMonitor: SystemHUDMonitor

    // Media & Audio
    let nowPlayingService: NowPlayingService

    // Productivity
    let pomodoroService: PomodoroTimerService
    let keepAwakeService: KeepAwakeService
    let calendarTasksService: CalendarTasksService
    let quickNotesService: QuickNotesService
    let weatherService: WeatherService

    // Dev & AI
    let aiUsageService: AIUsageTrackerService
    let agentApprovalsService: AgentApprovalsService
    let notchTerminalService: NotchTerminalService
    let systemStatsService: SystemStatsService

    // Face Unlock
    let faceUnlockCoordinator: FaceUnlockCoordinator

    private(set) var windowController: NotchWindowController<OpenNotchyTabContentView>?
    private var hasStarted = false

    init() {
        let islandState = IslandState()
        let settingsStore = SettingsStore()
        self.islandState = islandState
        self.settingsStore = settingsStore
        self.systemHUDMonitor = SystemHUDMonitor(islandState: islandState, settingsStore: settingsStore)

        self.nowPlayingService = NowPlayingService(islandState: islandState)

        self.pomodoroService = PomodoroTimerService(islandState: islandState)
        self.keepAwakeService = KeepAwakeService(islandState: islandState)
        self.calendarTasksService = CalendarTasksService()
        self.quickNotesService = QuickNotesService()
        self.weatherService = WeatherService(settingsStore: settingsStore)

        self.aiUsageService = AIUsageTrackerService()
        self.agentApprovalsService = AgentApprovalsService(settingsStore: settingsStore, islandState: islandState)
        self.notchTerminalService = NotchTerminalService()
        self.systemStatsService = SystemStatsService()

        self.faceUnlockCoordinator = FaceUnlockCoordinator(islandState: islandState, settings: settingsStore)
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        let controller = NotchWindowController(
            islandState: islandState,
            settingsStore: settingsStore
        ) { [weak self] tab in
            OpenNotchyTabContentView(tab: tab, coordinator: self)
        }
        self.windowController = controller
        controller.showIsland()

        systemHUDMonitor.start()
        if settingsStore.enableNowPlaying {
            nowPlayingService.start()
        }
        aiUsageService.startPolling()
        agentApprovalsService.startServer()
        systemStatsService.startMonitoring()

        Task { [weak self] in
            await self?.weatherService.refresh()
        }
    }

    func stop() {
        systemHUDMonitor.stop()
        nowPlayingService.stop()
        aiUsageService.stopPolling()
        agentApprovalsService.stopServer()
        systemStatsService.stopMonitoring()
        keepAwakeService.deactivate(showHUD: false)
        windowController?.hideIsland()
        hasStarted = false
    }

    func toggleIsland() {
        windowController?.toggleExpanded()
    }

    func openTab(_ tab: NotchTab) {
        islandState.expand(to: tab)
        windowController?.showIsland()
    }
}

struct OpenNotchyTabContentView: View {
    let tab: NotchTab
    weak var coordinator: AppCoordinator?

    var body: some View {
        if let coordinator {
            switch tab {
            case .media:
                MediaAudioDashboardView(
                    islandState: coordinator.islandState,
                    settings: coordinator.settingsStore,
                    nowPlayingService: coordinator.nowPlayingService
                )
            case .productivity:
                ProductivityDashboardView(
                    pomodoroService: coordinator.pomodoroService,
                    keepAwakeService: coordinator.keepAwakeService,
                    calendarTasksService: coordinator.calendarTasksService,
                    quickNotesService: coordinator.quickNotesService,
                    weatherService: coordinator.weatherService,
                    settingsStore: coordinator.settingsStore
                )
            case .devAI:
                DevAIToolsDashboardView(
                    aiUsage: coordinator.aiUsageService,
                    approvals: coordinator.agentApprovalsService,
                    terminal: coordinator.notchTerminalService,
                    systemStats: coordinator.systemStatsService
                )
            case .faceUnlock:
                FaceUnlockDashboardView(
                    coordinator: coordinator.faceUnlockCoordinator
                )
            case .settings:
                SettingsDashboardView(
                    settings: coordinator.settingsStore,
                    hudMonitor: coordinator.systemHUDMonitor,
                    onLayoutChanged: {
                        coordinator.windowController?.updateLayout()
                    }
                )
            }
        } else {
            Text("Loading OpenNotchy...")
                .foregroundColor(NotchTheme.secondaryText)
        }
    }
}
