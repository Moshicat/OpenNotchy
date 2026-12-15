import SwiftUI
import OpenNotchyCore

/// Custom Dynamic Island silhouette supporting hardware-notch concave top ears and floating-pill capsules.
public struct NotchSilhouetteShape: Shape {
    public var placement: ResolvedPlacement
    public var topEarRadius: CGFloat
    public var bottomCornerRadius: CGFloat

    public init(
        placement: ResolvedPlacement,
        topEarRadius: CGFloat = 10,
        bottomCornerRadius: CGFloat = 20
    ) {
        self.placement = placement
        self.topEarRadius = topEarRadius
        self.bottomCornerRadius = bottomCornerRadius
    }

    public func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else {
            return Path()
        }

        switch placement {
        case .floatingPill:
            let radius = min(bottomCornerRadius, rect.height / 2, rect.width / 2)
            return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)

        case .hardwareNotch:
            let ear = max(0, min(topEarRadius, rect.width * 0.10, rect.height * 0.45))
            let innerWidth = max(0, rect.width - (ear * 2))
            let bottomR = max(0, min(bottomCornerRadius, innerWidth * 0.45, max(0, rect.height - ear)))

            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + ear, y: rect.minY + ear),
                control: CGPoint(x: rect.minX + ear, y: rect.minY)
            )
            path.addLine(to: CGPoint(x: rect.minX + ear, y: rect.maxY - bottomR))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + ear + bottomR, y: rect.maxY),
                control: CGPoint(x: rect.minX + ear, y: rect.maxY)
            )
            path.addLine(to: CGPoint(x: rect.maxX - ear - bottomR, y: rect.maxY))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX - ear, y: rect.maxY - bottomR),
                control: CGPoint(x: rect.maxX - ear, y: rect.maxY)
            )
            path.addLine(to: CGPoint(x: rect.maxX - ear, y: rect.minY + ear))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX, y: rect.minY),
                control: CGPoint(x: rect.maxX - ear, y: rect.minY)
            )
            path.closeSubpath()
            return path
        }
    }
}

/// Fluid Liquid Glass Dynamic Island container morphing between collapsed, peek, HUD, and expanded modes.
public struct IslandShellView<Content: View>: View {
    private static var morphSpring: Animation { .spring(response: 0.28, dampingFraction: 0.84) }

    @ObservedObject public var islandState: IslandState
    @ObservedObject public var settingsStore: SettingsStore
    public let placement: ResolvedPlacement
    public let layout: NotchLayoutMetrics?
    public let onHoverChanged: ((Bool) -> Void)?
    public let onTapCollapsed: ((NotchTab?) -> Void)?
    public let onTogglePin: (() -> Void)?
    private let contentBuilder: (NotchTab) -> Content

    public init(
        islandState: IslandState,
        settingsStore: SettingsStore,
        placement: ResolvedPlacement = .hardwareNotch,
        layout: NotchLayoutMetrics? = nil,
        onHoverChanged: ((Bool) -> Void)? = nil,
        onTapCollapsed: ((NotchTab?) -> Void)? = nil,
        onTogglePin: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (NotchTab) -> Content
    ) {
        self.islandState = islandState
        self.settingsStore = settingsStore
        self.placement = placement
        self.layout = layout
        self.onHoverChanged = onHoverChanged
        self.onTapCollapsed = onTapCollapsed
        self.onTogglePin = onTogglePin
        self.contentBuilder = content
    }

    public var body: some View {
        let size = currentIslandSize
        let shape = NotchSilhouetteShape(
            placement: placement,
            topEarRadius: topEarRadius,
            bottomCornerRadius: bottomCornerRadius
        )

        ZStack(alignment: .top) {
            Color.clear

            islandSurface(shape: shape, size: size)
                .frame(width: size.width, height: size.height)
                .contentShape(shape)
                .onHover { hovering in
                    onHoverChanged?(hovering)
                }
                .onTapGesture {
                    if islandState.mode != .expanded {
                        let targetTab = islandState.primaryLiveActivity?.sourceTab
                        if let onTapCollapsed {
                            onTapCollapsed(targetTab)
                        } else {
                            islandState.expand(to: targetTab)
                        }
                    }
                }
                .padding(.top, topOffsetWithinPanel)
                .animation(Self.morphSpring, value: islandState.mode)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func islandSurface(shape: NotchSilhouetteShape, size: CGSize) -> some View {
        ZStack {
            shape
                .fill(NotchTheme.islandBackground)

            if settingsStore.liquidGlassEnabled {
                shape
                    .fill(
                        LinearGradient(
                            colors: [
                                NotchTheme.glassHighlight,
                                Color.white.opacity(0.03),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .allowsHitTesting(false)
            }

            activeModeContent
                .frame(width: size.width, height: size.height)
                .clipShape(shape)

            shape
                .stroke(
                    settingsStore.liquidGlassEnabled
                        ? NotchTheme.glassBorder
                        : Color.white.opacity(0.08),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        }
        .shadow(color: Color.black.opacity(0.32), radius: 6, x: 0, y: 3)
    }

    @ViewBuilder
    private var activeModeContent: some View {
        switch islandState.mode {
        case .collapsed:
            collapsedView
                .transition(.opacity)
        case .peek:
            peekView
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        case .hud:
            hudView
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        case .expanded:
            expandedView
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
        }
    }

    // MARK: - Collapsed Mode

    @ViewBuilder
    private var collapsedView: some View {
        if let activity = islandState.primaryLiveActivity {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: activity.systemImage)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(NotchTheme.accentBlue)
                    if placement == .floatingPill {
                        Text(activity.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(NotchTheme.primaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .padding(.leading, placement == .hardwareNotch ? 16 : 12)

                Spacer(minLength: placement == .hardwareNotch ? notchClearanceWidth + 12 : 12)

                HStack(spacing: 5) {
                    if let badge = activity.badgeText, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundColor(NotchTheme.secondaryText)
                            .lineLimit(1)
                    } else if let progress = activity.progress {
                        compactProgressDot(progress: progress)
                    } else {
                        Circle()
                            .fill(NotchTheme.accentGreen)
                            .frame(width: 6, height: 6)
                    }
                }
                .padding(.trailing, placement == .hardwareNotch ? 16 : 12)
            }
        } else if placement == .floatingPill {
            HStack(spacing: 6) {
                Circle()
                    .fill(NotchTheme.glassHighlight)
                    .frame(width: 6, height: 6)
                Text("OpenNotchy")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(NotchTheme.secondaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
        } else {
            Color.clear
        }
    }

    private func compactProgressDot(progress: Double) -> some View {
        let clamped = min(max(progress, 0), 1)
        return ZStack {
            Circle()
                .stroke(Color.white.opacity(0.2), lineWidth: 2)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(NotchTheme.accentBlue, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 12, height: 12)
    }

    // MARK: - Peek Mode

    private var peekView: some View {
        VStack(spacing: 0) {
            if notchTopInset > 0 {
                Color.clear
                    .frame(height: notchTopInset)
            }

            HStack(spacing: 12) {
                if let activity = islandState.primaryLiveActivity {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(NotchTheme.cardSurface)
                        Image(systemName: activity.systemImage)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(NotchTheme.accentBlue)
                    }
                    .frame(width: 34, height: 34)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(activity.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(NotchTheme.primaryText)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            if let badge = activity.badgeText, !badge.isEmpty {
                                Text(badge)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundColor(NotchTheme.accentBlue)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule().fill(NotchTheme.accentBlue.opacity(0.18))
                                    )
                            }
                        }

                        if let subtitle = activity.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 11))
                                .foregroundColor(NotchTheme.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } else if let progress = activity.progress {
                            liquidProgressBar(progress: progress, accent: NotchTheme.accentBlue)
                                .frame(height: 4)
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.down.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(NotchTheme.tertiaryText)
                } else {
                    HStack(spacing: 8) {
                        ForEach(NotchTab.allCases) { tab in
                            Button {
                                if let onTapCollapsed {
                                    onTapCollapsed(tab)
                                } else {
                                    islandState.expand(to: tab)
                                }
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: tab.systemImage)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(
                                            islandState.activeTab == tab
                                                ? NotchTheme.primaryText
                                                : NotchTheme.secondaryText
                                        )
                                    Text(tab.title)
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundColor(NotchTheme.tertiaryText)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(
                                            islandState.activeTab == tab
                                                ? NotchTheme.cardSurface
                                                : Color.clear
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, horizontalContentPadding)
            .padding(.top, 6)
            .padding(.bottom, 8)
        }
    }

    // MARK: - HUD Mode

    private var hudView: some View {
        Group {
            if let hud = islandState.activeHUD {
                let accent = hudAccentColor(for: hud)
                VStack(spacing: 0) {
                    if notchTopInset > 0 {
                        Color.clear
                            .frame(height: notchTopInset)
                    }

                    HStack(spacing: 10) {
                        Image(systemName: hud.systemImage)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(hud.isMuted ? NotchTheme.accentRed : accent)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(hud.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(NotchTheme.primaryText)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                if let subtitle = hud.subtitle, !subtitle.isEmpty {
                                    Text(subtitle)
                                        .font(.system(size: 11, weight: .medium, design: .rounded))
                                        .foregroundColor(NotchTheme.secondaryText)
                                        .lineLimit(1)
                                }
                            }

                            if let progress = hud.progress {
                                liquidProgressBar(
                                    progress: hud.isMuted ? 0 : progress,
                                    accent: hud.isMuted ? NotchTheme.accentRed : accent
                                )
                                .frame(height: 5)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, horizontalContentPadding)
                    .padding(.vertical, 6)
                }
            } else {
                collapsedView
            }
        }
    }

    // MARK: - Expanded Mode

    private var expandedView: some View {
        VStack(spacing: 0) {
            if notchTopInset > 0 {
                Color.clear
                    .frame(height: notchTopInset)
            }

            expandedHeaderBar
                .padding(.horizontal, horizontalContentPadding)
                .padding(.top, placement == .hardwareNotch ? 6 : 10)
                .padding(.bottom, 8)

            Rectangle()
                .fill(NotchTheme.glassBorder)
                .frame(height: 0.75)
                .padding(.horizontal, horizontalContentPadding)

            contentBuilder(islandState.activeTab)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, horizontalContentPadding)
                .padding(.vertical, 10)
        }
    }

    private var expandedHeaderBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(NotchTab.allCases) { tab in
                    let isSelected = islandState.activeTab == tab
                    Button {
                        withAnimation(NotchTheme.quickSpring) {
                            islandState.activeTab = tab
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 11, weight: .semibold))
                            Text(tab.title)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundColor(isSelected ? NotchTheme.primaryText : NotchTheme.secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(isSelected ? NotchTheme.cardSurfaceHover : Color.clear)
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            isSelected ? NotchTheme.glassBorder : Color.clear,
                                            lineWidth: 0.75
                                        )
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.title)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Button {
                    if let onTogglePin {
                        onTogglePin()
                    } else {
                        islandState.isPinnedOpen.toggle()
                    }
                } label: {
                    Image(systemName: islandState.isPinnedOpen ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(
                            islandState.isPinnedOpen
                                ? NotchTheme.accentBlue
                                : NotchTheme.secondaryText
                        )
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(
                                    islandState.isPinnedOpen
                                        ? NotchTheme.accentBlue.opacity(0.18)
                                        : NotchTheme.cardSurface
                                )
                        )
                }
                .buttonStyle(.plain)
                .help(islandState.isPinnedOpen ? "Unpin Island" : "Pin Island Open")
                .accessibilityLabel(islandState.isPinnedOpen ? "Unpin Island" : "Pin Island Open")

                Button {
                    islandState.collapse(force: true)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(NotchTheme.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(NotchTheme.cardSurface))
                }
                .buttonStyle(.plain)
                .help("Collapse Island")
                .accessibilityLabel("Collapse Island")
            }
        }
    }

    // MARK: - Helpers

    private func liquidProgressBar(progress: Double, accent: Color) -> some View {
        let clamped = min(max(progress, 0), 1)
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                Capsule()
                    .fill(accent)
                    .frame(width: max(0, proxy.size.width * clamped))
            }
        }
    }

    private func hudAccentColor(for hud: HUDNotification) -> Color {
        if let hex = hud.accentHex, let parsed = Color.fromHex(hex) {
            return parsed
        }
        switch hud.kind {
        case .volume:
            return NotchTheme.accentBlue
        case .brightness:
            return NotchTheme.accentOrange
        case .battery:
            return NotchTheme.accentGreen
        case .airpods:
            return NotchTheme.accentBlue
        case .focus:
            return NotchTheme.accentPurple
        case .keepAwake:
            return NotchTheme.accentOrange
        case .faceUnlock:
            return NotchTheme.accentGreen
        case .agentApproval:
            return NotchTheme.accentPurple
        case .custom:
            return NotchTheme.accentBlue
        }
    }

    private var horizontalContentPadding: CGFloat {
        placement == .hardwareNotch ? 20 : 14
    }

    private var notchTopInset: CGFloat {
        guard placement == .hardwareNotch else { return 0 }
        return layout?.hardwareNotchHeight ?? 34
    }

    private var notchClearanceWidth: CGFloat {
        guard placement == .hardwareNotch else { return 0 }
        return layout?.hardwareNotchWidth ?? 185
    }

    private var topEarRadius: CGFloat {
        switch islandState.mode {
        case .collapsed: return 8
        case .peek, .hud: return 10
        case .expanded: return 14
        }
    }

    private var bottomCornerRadius: CGFloat {
        switch islandState.mode {
        case .collapsed:
            return placement == .floatingPill ? 18 : 14
        case .peek:
            return 20
        case .hud:
            return 18
        case .expanded:
            return 26
        }
    }

    private var currentIslandSize: CGSize {
        let hasActivity = islandState.primaryLiveActivity != nil
        if let layout {
            return layout.rect(for: islandState.mode, hasLiveActivity: hasActivity).size
        }
        let scale = NotchGeometry.clampScale(settingsStore.islandScale)
        switch islandState.mode {
        case .collapsed:
            let base = placement == .floatingPill
                ? NotchGeometry.baseFloatingPillSize
                : CGSize(width: NotchGeometry.defaultNotchWidth, height: NotchGeometry.defaultNotchHeight)
            let width = base.width * scale + (hasActivity ? NotchGeometry.collapsedActivityWingWidth * scale : 0)
            let height = placement == .floatingPill ? base.height * scale : base.height
            return CGSize(width: width, height: height)
        case .peek:
            return CGSize(
                width: NotchGeometry.basePeekSize.width * scale,
                height: (NotchGeometry.basePeekSize.height * scale) + notchTopInset
            )
        case .hud:
            return CGSize(
                width: NotchGeometry.baseHUDSize.width * scale,
                height: (NotchGeometry.baseHUDSize.height * scale) + notchTopInset
            )
        case .expanded:
            return CGSize(
                width: NotchGeometry.baseExpandedSize.width * scale,
                height: (NotchGeometry.baseExpandedSize.height * scale) + notchTopInset
            )
        }
    }

    private var topOffsetWithinPanel: CGFloat {
        guard let layout else { return 0 }
        let activeRect = layout.rect(
            for: islandState.mode,
            hasLiveActivity: islandState.primaryLiveActivity != nil
        )
        return max(0, layout.panelFrame.maxY - activeRect.maxY)
    }
}

extension Color {
    /// Parses a `#RRGGBB` or `#RRGGBBAA` hex string into a SwiftUI `Color`.
    static func fromHex(_ hex: String) -> Color? {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else {
            return nil
        }

        switch cleaned.count {
        case 6:
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            return Color(red: r, green: g, blue: b)
        case 8:
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            return Color(red: r, green: g, blue: b, opacity: a)
        default:
            return nil
        }
    }
}
