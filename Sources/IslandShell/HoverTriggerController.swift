import Foundation
import OpenNotchyCore

/// Coordinates hover-to-peek delay, hover-exit collapse, click-to-expand, click-outside collapse, and pin toggle.
@MainActor
public final class HoverTriggerController {
    private let islandState: IslandState
    private let settingsStore: SettingsStore
    public var exitGraceDelayMs: Int

    private var enterTask: Task<Void, Never>?
    private var exitTask: Task<Void, Never>?

    public init(
        islandState: IslandState,
        settingsStore: SettingsStore,
        exitGraceDelayMs: Int = 180
    ) {
        self.islandState = islandState
        self.settingsStore = settingsStore
        self.exitGraceDelayMs = max(0, exitGraceDelayMs)
    }

    deinit {
        enterTask?.cancel()
        exitTask?.cancel()
    }

    /// Called when the pointer enters the active island hit region.
    public func handleMouseEntered() {
        exitTask?.cancel()
        exitTask = nil
        islandState.isHovered = true

        guard islandState.mode == .collapsed || islandState.mode == .hud else {
            return
        }

        enterTask?.cancel()
        let delayMs = max(0, settingsStore.hoverTriggerDelayMs)

        if delayMs == 0 {
            if islandState.isHovered && (islandState.mode == .collapsed || islandState.mode == .hud) {
                islandState.mode = .peek
            }
            return
        }

        enterTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.islandState.isHovered && (self.islandState.mode == .collapsed || self.islandState.mode == .hud) {
                self.islandState.mode = .peek
            }
        }
    }

    /// Called when the pointer leaves the active island hit region.
    public func handleMouseExited() {
        enterTask?.cancel()
        enterTask = nil
        islandState.isHovered = false

        guard islandState.mode == .peek else {
            return
        }

        exitTask?.cancel()
        let graceMs = max(0, exitGraceDelayMs)

        if graceMs == 0 {
            if !islandState.isHovered && islandState.mode == .peek {
                islandState.collapse(force: false)
            }
            return
        }

        exitTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(graceMs) * 1_000_000)
            guard !Task.isCancelled, let self else { return }
            if !self.islandState.isHovered && self.islandState.mode == .peek {
                self.islandState.collapse(force: false)
            }
        }
    }

    /// Called when the user clicks the island while collapsed, peeking, or showing a HUD.
    public func handleIslandClicked(tab: NotchTab? = nil) {
        cancelPendingTransitions()
        if islandState.mode != .expanded {
            islandState.expand(to: tab)
        }
    }

    /// Called when the user clicks outside the island bounds.
    public func handleClickOutside() {
        cancelPendingTransitions()
        guard islandState.mode == .expanded || islandState.mode == .peek else {
            return
        }
        islandState.collapse(force: false)
    }

    /// Toggles the expanded state directly (e.g. from menu bar or keyboard shortcut).
    public func toggleExpanded() {
        cancelPendingTransitions()
        if islandState.mode == .expanded {
            islandState.collapse(force: true)
        } else {
            islandState.expand()
        }
    }

    /// Toggles whether the island stays pinned open when clicking outside.
    public func togglePin() {
        cancelPendingTransitions()
        if islandState.isPinnedOpen {
            islandState.isPinnedOpen = false
        } else {
            if islandState.mode != .expanded {
                islandState.expand()
            }
            islandState.isPinnedOpen = true
        }
    }

    /// Cancels any scheduled hover enter or exit transitions.
    public func cancelPendingTransitions() {
        enterTask?.cancel()
        enterTask = nil
        exitTask?.cancel()
        exitTask = nil
    }
}
