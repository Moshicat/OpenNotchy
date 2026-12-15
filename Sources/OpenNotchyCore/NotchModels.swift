import Foundation
import SwiftUI

/// Primary navigation tabs inside the expanded OpenNotchy Dynamic Island.
public enum NotchTab: String, CaseIterable, Identifiable, Codable, Sendable {
    case media
    case productivity
    case devAI
    case faceUnlock
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .media: return "Media"
        case .productivity: return "Focus"
        case .devAI: return "Dev & AI"
        case .faceUnlock: return "Face ID"
        case .settings: return "Settings"
        }
    }

    public var systemImage: String {
        switch self {
        case .media: return "music.note"
        case .productivity: return "timer"
        case .devAI: return "terminal"
        case .faceUnlock: return "faceid"
        case .settings: return "slider.horizontal.3"
        }
    }
}

/// Visual presentation mode of the Dynamic Island.
public enum IslandPresentationMode: String, CaseIterable, Codable, Sendable {
    case collapsed
    case peek
    case expanded
    case hud
}

/// Display placement style for Macs with or without a hardware notch.
public enum IslandPlacementStyle: String, CaseIterable, Codable, Sendable {
    case automatic
    case hardwareNotch
    case floatingPill

    public var label: String {
        switch self {
        case .automatic: return "Automatic"
        case .hardwareNotch: return "Notch Attached"
        case .floatingPill: return "Floating Pill"
        }
    }
}

/// System HUD event displayed transiently inside the notch/pill.
public enum HUDKind: String, Codable, Sendable, Equatable {
    case volume
    case brightness
    case battery
    case airpods
    case focus
    case keepAwake
    case faceUnlock
    case agentApproval
    case custom
}

public struct HUDNotification: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: HUDKind
    public let title: String
    public let subtitle: String?
    public let systemImage: String
    public let progress: Double?
    public let isMuted: Bool
    public let accentHex: String?
    public let duration: TimeInterval

    public init(
        id: UUID = UUID(),
        kind: HUDKind,
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        progress: Double? = nil,
        isMuted: Bool = false,
        accentHex: String? = nil,
        duration: TimeInterval = 2.0
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.progress = progress
        self.isMuted = isMuted
        self.accentHex = accentHex
        self.duration = duration
    }
}

/// Compact glanceable live activity shown in the collapsed island wings.
public struct LiveActivityItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let sourceTab: NotchTab
    public let title: String
    public let subtitle: String?
    public let systemImage: String
    public let badgeText: String?
    public let progress: Double?
    public let priority: Int

    public init(
        id: String,
        sourceTab: NotchTab,
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        badgeText: String? = nil,
        progress: Double? = nil,
        priority: Int = 0
    ) {
        self.id = id
        self.sourceTab = sourceTab
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.badgeText = badgeText
        self.progress = progress
        self.priority = priority
    }
}

/// Shared observable coordinator for island presentation, HUDs, and live activities.
@MainActor
public final class IslandState: ObservableObject {
    @Published public var mode: IslandPresentationMode = .collapsed
    @Published public var activeTab: NotchTab = .media
    @Published public var activeHUD: HUDNotification?
    @Published public var liveActivities: [LiveActivityItem] = []
    @Published public var isHovered: Bool = false
    @Published public var isPinnedOpen: Bool = false

    private var hudDismissTask: Task<Void, Never>?

    public init() {}

    public func showHUD(_ notification: HUDNotification) {
        hudDismissTask?.cancel()
        activeHUD = notification
        if mode == .collapsed {
            mode = .hud
        }
        let duration = max(0.5, notification.duration)
        let id = notification.id
        hudDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if self?.activeHUD?.id == id {
                self?.activeHUD = nil
                if self?.mode == .hud {
                    self?.mode = .collapsed
                }
            }
        }
    }

    public func dismissHUD() {
        hudDismissTask?.cancel()
        activeHUD = nil
        if mode == .hud {
            mode = .collapsed
        }
    }

    public func upsertLiveActivity(_ item: LiveActivityItem) {
        if let idx = liveActivities.firstIndex(where: { $0.id == item.id }) {
            liveActivities[idx] = item
        } else {
            liveActivities.append(item)
        }
        liveActivities.sort { $0.priority > $1.priority }
    }

    public func removeLiveActivity(id: String) {
        liveActivities.removeAll { $0.id == id }
    }

    public var primaryLiveActivity: LiveActivityItem? {
        liveActivities.first
    }

    public func expand(to tab: NotchTab? = nil) {
        if let tab {
            activeTab = tab
        }
        mode = .expanded
    }

    public func collapse(force: Bool = false) {
        if isPinnedOpen && !force { return }
        mode = activeHUD != nil ? .hud : .collapsed
    }
}
