import AppKit
import Combine
import Foundation
import OpenNotchyCore
import SwiftUI

/// Manages the lifecycle, screen geometry, pointer hit-testing, and SwiftUI hosting of `NotchPanel`.
@MainActor
public final class NotchWindowController<Content: View>: NSWindowController {
    public let islandState: IslandState
    public let settingsStore: SettingsStore
    public let hoverController: HoverTriggerController

    private let layoutStore: IslandLayoutStore
    private let monitorBox = EventMonitorBox()
    private var cancellables: Set<AnyCancellable> = []
    private var preferredScreen: NSScreen?
    private var pointerInsideActiveIsland: Bool = false
    private var lastOutsideMoveCheckUptime: TimeInterval = 0
    private static var outsideMoveThrottleInterval: TimeInterval { 1.0 / 45.0 }

    public var currentLayout: NotchLayoutMetrics {
        layoutStore.layout
    }

    public var notchPanel: NotchPanel? {
        window as? NotchPanel
    }

    public init(
        islandState: IslandState,
        settingsStore: SettingsStore,
        screen: NSScreen? = nil,
        @ViewBuilder content: @escaping (NotchTab) -> Content
    ) {
        self.islandState = islandState
        self.settingsStore = settingsStore
        self.preferredScreen = screen
        self.hoverController = HoverTriggerController(
            islandState: islandState,
            settingsStore: settingsStore
        )

        let initialMetrics: ScreenMetrics
        if let targetScreen = NotchGeometry.preferredScreen(preferred: screen) {
            initialMetrics = ScreenMetrics(screen: targetScreen)
        } else {
            initialMetrics = ScreenMetrics(
                frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)
            )
        }

        let initialLayout = NotchGeometry.computeLayout(
            for: initialMetrics,
            placementStyle: settingsStore.placementStyle,
            islandScale: settingsStore.islandScale
        )
        self.layoutStore = IslandLayoutStore(layout: initialLayout)

        let panel = NotchPanel(contentRect: initialLayout.panelFrame)
        super.init(window: panel)

        let hoverRef = self.hoverController
        let rootView = NotchHostView(
            islandState: islandState,
            settingsStore: settingsStore,
            layoutStore: layoutStore,
            onHoverChanged: { _ in },
            onTapCollapsed: { tab in
                hoverRef.handleIslandClicked(tab: tab)
            },
            onTogglePin: {
                hoverRef.togglePin()
            },
            content: content
        )

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.frame = CGRect(origin: .zero, size: initialLayout.panelFrame.size)
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView

        bindStateObservers()
        installScreenObserver()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported for NotchWindowController")
    }

    /// Displays the floating island panel and starts global hover/click monitoring.
    public func showIsland() {
        updateLayout(for: preferredScreen)
        notchPanel?.orderFrontRegardless()
        installEventMonitors()
        syncMouseInteraction(at: NSEvent.mouseLocation)
    }

    /// Hides the floating island panel and stops event monitors.
    public func hideIsland() {
        hoverController.cancelPendingTransitions()
        monitorBox.removeEventMonitors()
        pointerInsideActiveIsland = false
        notchPanel?.ignoresMouseEvents = true
        notchPanel?.orderOut(nil)
    }

    /// Recomputes notch/pill geometry for the target or active screen and updates the panel frame.
    public func updateLayout(for screen: NSScreen? = nil) {
        if let screen {
            preferredScreen = screen
        }
        guard let targetScreen = NotchGeometry.preferredScreen(preferred: preferredScreen) else {
            return
        }

        let updatedLayout = NotchGeometry.computeLayout(
            for: targetScreen,
            placementStyle: settingsStore.placementStyle,
            islandScale: settingsStore.islandScale
        )
        layoutStore.layout = updatedLayout

        if let panel = notchPanel, panel.frame != updatedLayout.panelFrame {
            panel.setFrame(updatedLayout.panelFrame, display: true, animate: false)
        }
        syncMouseInteraction(at: NSEvent.mouseLocation)
    }

    /// Toggles the island between expanded and collapsed states.
    public func toggleExpanded() {
        hoverController.toggleExpanded()
    }

    /// Toggles whether the island stays pinned open.
    public func togglePin() {
        hoverController.togglePin()
    }

    // MARK: - Private

    private func bindStateObservers() {
        islandState.$mode
            .receive(on: RunLoop.main)
            .sink { [weak self] mode in
                guard let self else { return }
                let shouldAllowKey = (mode == .expanded)
                if let panel = self.notchPanel, panel.allowsKeyStatus != shouldAllowKey {
                    panel.allowsKeyStatus = shouldAllowKey
                }
                self.syncMouseInteraction(at: NSEvent.mouseLocation)
            }
            .store(in: &cancellables)

        islandState.$liveActivities
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.syncMouseInteraction(at: NSEvent.mouseLocation)
            }
            .store(in: &cancellables)

        settingsStore.$placementStyle
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateLayout()
            }
            .store(in: &cancellables)

        settingsStore.$islandScale
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateLayout()
            }
            .store(in: &cancellables)
    }

    private func installScreenObserver() {
        let token = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.runOnMainActor {
                self.updateLayout()
            }
        }
        monitorBox.addNotificationToken(token)
    }

    private func installEventMonitors() {
        monitorBox.removeEventMonitors()

        if let globalMove = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged],
            handler: { [weak self] _ in
                guard let self else { return }
                self.runOnMainActor {
                    self.handlePointerMoved(to: NSEvent.mouseLocation)
                }
            }
        ) {
            monitorBox.addEventMonitor(globalMove)
        }

        if let localMove = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged],
            handler: { [weak self] event in
                if let self {
                    self.runOnMainActor {
                        self.handlePointerMoved(to: NSEvent.mouseLocation)
                    }
                }
                return event
            }
        ) {
            monitorBox.addEventMonitor(localMove)
        }

        if let globalClick = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown],
            handler: { [weak self] _ in
                guard let self else { return }
                self.runOnMainActor {
                    self.handlePointerClicked(at: NSEvent.mouseLocation)
                }
            }
        ) {
            monitorBox.addEventMonitor(globalClick)
        }

        if let localClick = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown],
            handler: { [weak self] event in
                if let self {
                    self.runOnMainActor {
                        self.handlePointerClicked(at: NSEvent.mouseLocation)
                    }
                }
                return event
            }
        ) {
            monitorBox.addEventMonitor(localClick)
        }
    }

    nonisolated private func runOnMainActor(_ action: @MainActor @escaping () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(action)
        } else {
            Task { @MainActor in
                action()
            }
        }
    }

    private func activeHitRect() -> CGRect {
        let hasActivity = islandState.primaryLiveActivity != nil
        let rect = currentLayout.rect(for: islandState.mode, hasLiveActivity: hasActivity)
        if islandState.mode == .collapsed {
            return rect.insetBy(dx: -4, dy: -4)
        }
        return rect
    }

    private func handlePointerMoved(to location: NSPoint) {
        if !pointerInsideActiveIsland {
            let now = ProcessInfo.processInfo.systemUptime
            if (now - lastOutsideMoveCheckUptime) < Self.outsideMoveThrottleInterval {
                return
            }
            lastOutsideMoveCheckUptime = now
        }
        syncMouseInteraction(at: location)
    }

    private func handlePointerClicked(at location: NSPoint) {
        let hitRect = activeHitRect()
        if !hitRect.contains(location) {
            hoverController.handleClickOutside()
        }
    }

    private func syncMouseInteraction(at location: NSPoint) {
        let inside = activeHitRect().contains(location)
        let shouldIgnoreMouse = !inside
        if let panel = notchPanel, panel.ignoresMouseEvents != shouldIgnoreMouse {
            panel.ignoresMouseEvents = shouldIgnoreMouse
        }

        if inside != pointerInsideActiveIsland {
            pointerInsideActiveIsland = inside
            if inside {
                hoverController.handleMouseEntered()
            } else {
                hoverController.handleMouseExited()
            }
        }
    }
}

@MainActor
private final class IslandLayoutStore: ObservableObject {
    @Published var layout: NotchLayoutMetrics

    init(layout: NotchLayoutMetrics) {
        self.layout = layout
    }
}

private struct NotchHostView<Content: View>: View {
    @ObservedObject var islandState: IslandState
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var layoutStore: IslandLayoutStore
    let onHoverChanged: (Bool) -> Void
    let onTapCollapsed: (NotchTab?) -> Void
    let onTogglePin: () -> Void
    let content: (NotchTab) -> Content

    var body: some View {
        IslandShellView(
            islandState: islandState,
            settingsStore: settingsStore,
            placement: layoutStore.layout.placement,
            layout: layoutStore.layout,
            onHoverChanged: onHoverChanged,
            onTapCollapsed: onTapCollapsed,
            onTogglePin: onTogglePin,
            content: content
        )
    }
}

private final class EventMonitorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var eventMonitors: [Any] = []
    private var notificationTokens: [NSObjectProtocol] = []

    func addEventMonitor(_ monitor: Any) {
        lock.lock()
        eventMonitors.append(monitor)
        lock.unlock()
    }

    func addNotificationToken(_ token: NSObjectProtocol) {
        lock.lock()
        notificationTokens.append(token)
        lock.unlock()
    }

    func removeEventMonitors() {
        lock.lock()
        let monitors = eventMonitors
        eventMonitors.removeAll()
        lock.unlock()
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
    }

    deinit {
        lock.lock()
        let monitors = eventMonitors
        let tokens = notificationTokens
        eventMonitors.removeAll()
        notificationTokens.removeAll()
        lock.unlock()

        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
