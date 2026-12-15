import AppKit
import CoreGraphics
import Foundation
import OpenNotchyCore

/// Pure geometric snapshot of an NSScreen's notch and safe-area properties for deterministic layout & testing.
public struct ScreenMetrics: Equatable, Sendable {
    public let frame: CGRect
    public let visibleFrame: CGRect
    public let safeAreaTopInset: CGFloat
    public let auxiliaryTopLeftArea: CGRect?
    public let auxiliaryTopRightArea: CGRect?

    public init(
        frame: CGRect,
        visibleFrame: CGRect,
        safeAreaTopInset: CGFloat = 0,
        auxiliaryTopLeftArea: CGRect? = nil,
        auxiliaryTopRightArea: CGRect? = nil
    ) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaTopInset = max(0, safeAreaTopInset)
        self.auxiliaryTopLeftArea = auxiliaryTopLeftArea
        self.auxiliaryTopRightArea = auxiliaryTopRightArea
    }

    @MainActor
    public init(screen: NSScreen) {
        self.frame = screen.frame
        self.visibleFrame = screen.visibleFrame
        self.safeAreaTopInset = max(0, screen.safeAreaInsets.top)
        self.auxiliaryTopLeftArea = screen.auxiliaryTopLeftArea
        self.auxiliaryTopRightArea = screen.auxiliaryTopRightArea
    }

    /// Returns true when the display reports a physical camera housing cutout at the top edge.
    public var hasHardwareNotch: Bool {
        if safeAreaTopInset > 0 {
            return true
        }
        if let left = auxiliaryTopLeftArea,
           let right = auxiliaryTopRightArea,
           left.width > 0,
           right.width > 0,
           (right.minX - left.maxX) > 0 {
            return true
        }
        return false
    }

    /// Exact physical notch dimensions when present on this display.
    public var hardwareNotchSize: CGSize? {
        guard hasHardwareNotch else { return nil }

        let notchWidth: CGFloat
        if let left = auxiliaryTopLeftArea,
           let right = auxiliaryTopRightArea,
           left.width > 0,
           right.width > 0,
           (right.minX - left.maxX) > 20 {
            notchWidth = right.minX - left.maxX
        } else {
            notchWidth = NotchGeometry.defaultNotchWidth
        }

        let notchHeight: CGFloat
        if safeAreaTopInset > 0 {
            notchHeight = safeAreaTopInset
        } else if let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea {
            let auxHeight = max(left.height, right.height)
            notchHeight = auxHeight > 0 ? auxHeight : NotchGeometry.defaultNotchHeight
        } else {
            notchHeight = NotchGeometry.defaultNotchHeight
        }

        return CGSize(width: notchWidth, height: notchHeight)
    }
}

/// Concrete placement mode after resolving `.automatic` against screen capabilities.
public enum ResolvedPlacement: String, Equatable, Sendable {
    case hardwareNotch
    case floatingPill
}

/// Complete set of screen-space rectangles (AppKit bottom-left origin) for every island presentation state.
public struct NotchLayoutMetrics: Equatable, Sendable {
    public let placement: ResolvedPlacement
    public let scale: CGFloat
    public let screenFrame: CGRect
    public let hardwareNotchHeight: CGFloat
    public let hardwareNotchWidth: CGFloat
    public let collapsedRect: CGRect
    public let collapsedWithActivityRect: CGRect
    public let peekRect: CGRect
    public let hudRect: CGRect
    public let expandedRect: CGRect
    public let floatingPillRect: CGRect
    public let panelFrame: CGRect

    public init(
        placement: ResolvedPlacement,
        scale: CGFloat,
        screenFrame: CGRect,
        hardwareNotchHeight: CGFloat = 0,
        hardwareNotchWidth: CGFloat = 0,
        collapsedRect: CGRect,
        collapsedWithActivityRect: CGRect,
        peekRect: CGRect,
        hudRect: CGRect,
        expandedRect: CGRect,
        floatingPillRect: CGRect,
        panelFrame: CGRect
    ) {
        self.placement = placement
        self.scale = scale
        self.screenFrame = screenFrame
        self.hardwareNotchHeight = hardwareNotchHeight
        self.hardwareNotchWidth = hardwareNotchWidth
        self.collapsedRect = collapsedRect
        self.collapsedWithActivityRect = collapsedWithActivityRect
        self.peekRect = peekRect
        self.hudRect = hudRect
        self.expandedRect = expandedRect
        self.floatingPillRect = floatingPillRect
        self.panelFrame = panelFrame
    }

    /// Returns the active screen-space rectangle for the given presentation mode.
    public func rect(for mode: IslandPresentationMode, hasLiveActivity: Bool = false) -> CGRect {
        switch mode {
        case .collapsed:
            return hasLiveActivity ? collapsedWithActivityRect : collapsedRect
        case .peek:
            return peekRect
        case .hud:
            return hudRect
        case .expanded:
            return expandedRect
        }
    }
}

/// Computes hardware notch and floating-pill geometry across built-in and external displays.
public enum NotchGeometry {
    public static let defaultNotchWidth: CGFloat = 200
    public static let defaultNotchHeight: CGFloat = 32
    public static let floatingPillTopMargin: CGFloat = 10
    public static let collapsedActivityWingWidth: CGFloat = 104
    public static let panelShadowPadding: CGFloat = 24
    public static let horizontalScreenInset: CGFloat = 12
    public static let verticalScreenInset: CGFloat = 20

    public static let baseFloatingPillSize = CGSize(width: 210, height: 34)
    public static let basePeekSize = CGSize(width: 340, height: 68)
    public static let baseHUDSize = CGSize(width: 300, height: 46)
    public static let baseExpandedSize = CGSize(width: 620, height: 320)

    public static let minScale: CGFloat = 0.75
    public static let maxScale: CGFloat = 1.35

    /// Clamps user-configured island scale to a safe visual range.
    public static func clampScale(_ scale: Double) -> CGFloat {
        guard scale.isFinite else { return 1.0 }
        return min(max(CGFloat(scale), minScale), maxScale)
    }

    /// Resolves `IslandPlacementStyle` into either `.hardwareNotch` or `.floatingPill`.
    public static func resolvePlacement(
        for metrics: ScreenMetrics,
        style: IslandPlacementStyle
    ) -> ResolvedPlacement {
        switch style {
        case .automatic:
            return metrics.hasHardwareNotch ? .hardwareNotch : .floatingPill
        case .hardwareNotch:
            return .hardwareNotch
        case .floatingPill:
            return .floatingPill
        }
    }

    /// Computes all island presentation rects in AppKit screen coordinates for the supplied screen metrics.
    public static func computeLayout(
        for metrics: ScreenMetrics,
        placementStyle: IslandPlacementStyle,
        islandScale: Double
    ) -> NotchLayoutMetrics {
        let scale = clampScale(islandScale)
        let placement = resolvePlacement(for: metrics, style: placementStyle)
        let screenFrame = metrics.frame
        let maxWidth = max(120, screenFrame.width - (horizontalScreenInset * 2))
        let maxHeight = max(32, screenFrame.height - (verticalScreenInset * 2))

        let topEdgeY: CGFloat
        switch placement {
        case .hardwareNotch:
            topEdgeY = screenFrame.maxY
        case .floatingPill:
            topEdgeY = floatingPillTopAnchor(for: metrics)
        }

        let pillTopEdgeY = floatingPillTopAnchor(for: metrics)
        let floatingPillSize = clampedSize(
            CGSize(
                width: baseFloatingPillSize.width * scale,
                height: baseFloatingPillSize.height * scale
            ),
            maxWidth: maxWidth,
            maxHeight: maxHeight
        )
        let floatingPillRect = centeredTopRect(
            size: floatingPillSize,
            centerX: screenFrame.midX,
            topY: pillTopEdgeY
        )

        let physicalNotch = metrics.hardwareNotchSize ?? CGSize(
            width: defaultNotchWidth,
            height: defaultNotchHeight
        )

        let hardwareNotchHeight: CGFloat = placement == .hardwareNotch
            ? max(physicalNotch.height, 34)
            : 0
        let hardwareNotchWidth: CGFloat = placement == .hardwareNotch
            ? max(physicalNotch.width, 185)
            : 0
        let notchTopInset = hardwareNotchHeight

        let collapsedSize: CGSize
        switch placement {
        case .hardwareNotch:
            let minNotchWidth = physicalNotch.width
            let minNotchHeight = physicalNotch.height
            collapsedSize = clampedSize(
                CGSize(
                    width: max(minNotchWidth, physicalNotch.width * scale),
                    height: max(minNotchHeight, physicalNotch.height)
                ),
                maxWidth: maxWidth,
                maxHeight: maxHeight
            )
        case .floatingPill:
            collapsedSize = floatingPillSize
        }

        let collapsedRect = centeredTopRect(
            size: collapsedSize,
            centerX: screenFrame.midX,
            topY: topEdgeY
        )

        let collapsedActivityBaseWidth = placement == .hardwareNotch
            ? max(collapsedSize.width, hardwareNotchWidth)
            : collapsedSize.width
        let collapsedActivitySize = clampedSize(
            CGSize(
                width: collapsedActivityBaseWidth + (collapsedActivityWingWidth * scale),
                height: collapsedSize.height
            ),
            maxWidth: maxWidth,
            maxHeight: maxHeight
        )
        let collapsedWithActivityRect = centeredTopRect(
            size: collapsedActivitySize,
            centerX: screenFrame.midX,
            topY: topEdgeY
        )

        let minHeight = placement == .hardwareNotch ? hardwareNotchHeight : floatingPillSize.height
        let minWidth = collapsedSize.width

        let peekSize = clampedSize(
            CGSize(
                width: max(minWidth, basePeekSize.width * scale),
                height: max(minHeight, (basePeekSize.height * scale) + notchTopInset)
            ),
            maxWidth: maxWidth,
            maxHeight: maxHeight
        )
        let peekRect = centeredTopRect(
            size: peekSize,
            centerX: screenFrame.midX,
            topY: topEdgeY
        )

        let hudSize = clampedSize(
            CGSize(
                width: max(minWidth, baseHUDSize.width * scale),
                height: max(minHeight, (baseHUDSize.height * scale) + notchTopInset)
            ),
            maxWidth: maxWidth,
            maxHeight: maxHeight
        )
        let hudRect = centeredTopRect(
            size: hudSize,
            centerX: screenFrame.midX,
            topY: topEdgeY
        )

        let expandedSize = clampedSize(
            CGSize(
                width: max(minWidth, baseExpandedSize.width * scale),
                height: max(minHeight, (baseExpandedSize.height * scale) + notchTopInset)
            ),
            maxWidth: maxWidth,
            maxHeight: maxHeight
        )
        let expandedRect = centeredTopRect(
            size: expandedSize,
            centerX: screenFrame.midX,
            topY: topEdgeY
        )

        let unionRect = collapsedRect
            .union(collapsedWithActivityRect)
            .union(peekRect)
            .union(hudRect)
            .union(expandedRect)

        let paddedWidth = min(screenFrame.width, unionRect.width + (panelShadowPadding * 2))
        let topPad: CGFloat = placement == .hardwareNotch ? 0 : min(panelShadowPadding, max(0, screenFrame.maxY - unionRect.maxY))
        let bottomPad = panelShadowPadding
        let paddedHeight = min(screenFrame.height, unionRect.height + topPad + bottomPad)
        let panelTopY = min(screenFrame.maxY, unionRect.maxY + topPad)
        let panelFrame = CGRect(
            x: round(screenFrame.midX - paddedWidth / 2),
            y: round(panelTopY - paddedHeight),
            width: round(paddedWidth),
            height: round(paddedHeight)
        )

        return NotchLayoutMetrics(
            placement: placement,
            scale: scale,
            screenFrame: screenFrame,
            hardwareNotchHeight: hardwareNotchHeight,
            hardwareNotchWidth: hardwareNotchWidth,
            collapsedRect: collapsedRect,
            collapsedWithActivityRect: collapsedWithActivityRect,
            peekRect: peekRect,
            hudRect: hudRect,
            expandedRect: expandedRect,
            floatingPillRect: floatingPillRect,
            panelFrame: panelFrame
        )
    }

    @MainActor
    public static func computeLayout(
        for screen: NSScreen,
        placementStyle: IslandPlacementStyle,
        islandScale: Double
    ) -> NotchLayoutMetrics {
        computeLayout(
            for: ScreenMetrics(screen: screen),
            placementStyle: placementStyle,
            islandScale: islandScale
        )
    }

    /// Selects the preferred display for hosting the island.
    @MainActor
    public static func preferredScreen(preferred: NSScreen? = nil) -> NSScreen? {
        if let preferred {
            return preferred
        }
        let mouseLocation = NSEvent.mouseLocation
        if let hoveredScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) {
            return hoveredScreen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private static func floatingPillTopAnchor(for metrics: ScreenMetrics) -> CGFloat {
        if metrics.visibleFrame.maxY < metrics.frame.maxY {
            return metrics.visibleFrame.maxY - floatingPillTopMargin
        }
        return metrics.frame.maxY - floatingPillTopMargin
    }

    private static func clampedSize(_ size: CGSize, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        CGSize(
            width: round(min(size.width, maxWidth)),
            height: round(min(size.height, maxHeight))
        )
    }

    private static func centeredTopRect(size: CGSize, centerX: CGFloat, topY: CGFloat) -> CGRect {
        CGRect(
            x: round(centerX - (size.width / 2)),
            y: round(topY - size.height),
            width: size.width,
            height: size.height
        )
    }
}
