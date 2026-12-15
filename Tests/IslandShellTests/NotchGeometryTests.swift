import CoreGraphics
import OpenNotchyCore
import XCTest
@testable import IslandShell

final class NotchGeometryTests: XCTestCase {
    private func makeNotchScreenMetrics() -> ScreenMetrics {
        // 14-inch MacBook Pro logical dimensions: 1512 x 982, 37pt notch height, 180pt notch width
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visibleFrame = CGRect(x: 0, y: 0, width: 1512, height: 945)
        let leftAux = CGRect(x: 0, y: 945, width: 666, height: 37)
        let rightAux = CGRect(x: 846, y: 945, width: 666, height: 37)
        return ScreenMetrics(
            frame: frame,
            visibleFrame: visibleFrame,
            safeAreaTopInset: 37,
            auxiliaryTopLeftArea: leftAux,
            auxiliaryTopRightArea: rightAux
        )
    }

    private func makeExternalDisplayMetrics() -> ScreenMetrics {
        let frame = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let visibleFrame = CGRect(x: 0, y: 0, width: 2560, height: 1415)
        return ScreenMetrics(
            frame: frame,
            visibleFrame: visibleFrame,
            safeAreaTopInset: 0,
            auxiliaryTopLeftArea: nil,
            auxiliaryTopRightArea: nil
        )
    }

    func testHardwareNotchDetectionAndExactDimensions() {
        let notchMetrics = makeNotchScreenMetrics()
        XCTAssertTrue(notchMetrics.hasHardwareNotch)
        XCTAssertEqual(notchMetrics.hardwareNotchSize, CGSize(width: 180, height: 37))

        let externalMetrics = makeExternalDisplayMetrics()
        XCTAssertFalse(externalMetrics.hasHardwareNotch)
        XCTAssertNil(externalMetrics.hardwareNotchSize)
    }

    func testPlacementResolutionRespectsAutomaticAndOverrides() {
        let notchMetrics = makeNotchScreenMetrics()
        let externalMetrics = makeExternalDisplayMetrics()

        XCTAssertEqual(
            NotchGeometry.resolvePlacement(for: notchMetrics, style: .automatic),
            .hardwareNotch
        )
        XCTAssertEqual(
            NotchGeometry.resolvePlacement(for: externalMetrics, style: .automatic),
            .floatingPill
        )
        XCTAssertEqual(
            NotchGeometry.resolvePlacement(for: notchMetrics, style: .floatingPill),
            .floatingPill
        )
        XCTAssertEqual(
            NotchGeometry.resolvePlacement(for: externalMetrics, style: .hardwareNotch),
            .hardwareNotch
        )
    }

    func testHardwareNotchLayoutTopAlignedAndHorizontallyCentered() {
        let metrics = makeNotchScreenMetrics()
        let layout = NotchGeometry.computeLayout(
            for: metrics,
            placementStyle: .automatic,
            islandScale: 1.0
        )

        XCTAssertEqual(layout.placement, .hardwareNotch)
        XCTAssertEqual(layout.scale, 1.0, accuracy: 0.001)

        // All hardware-notch rects must sit flush against screenFrame.maxY and centered on midX
        for rect in [layout.collapsedRect, layout.collapsedWithActivityRect, layout.peekRect, layout.hudRect, layout.expandedRect] {
            XCTAssertEqual(rect.maxY, metrics.frame.maxY, accuracy: 1.0)
            XCTAssertEqual(rect.midX, metrics.frame.midX, accuracy: 1.0)
        }

        XCTAssertEqual(layout.collapsedRect.width, 180, accuracy: 1.0)
        XCTAssertEqual(layout.collapsedRect.height, 37, accuracy: 1.0)
        XCTAssertEqual(layout.hardwareNotchHeight, 37, accuracy: 1.0)
        XCTAssertEqual(layout.hardwareNotchWidth, 185, accuracy: 1.0)
        XCTAssertEqual(
            layout.peekRect.height,
            NotchGeometry.basePeekSize.height + layout.hardwareNotchHeight,
            accuracy: 1.0
        )
        XCTAssertEqual(
            layout.hudRect.height,
            NotchGeometry.baseHUDSize.height + layout.hardwareNotchHeight,
            accuracy: 1.0
        )
        XCTAssertEqual(
            layout.expandedRect.height,
            NotchGeometry.baseExpandedSize.height + layout.hardwareNotchHeight,
            accuracy: 1.0
        )
        XCTAssertGreaterThan(layout.collapsedWithActivityRect.width, layout.hardwareNotchWidth)
        XCTAssertGreaterThan(layout.peekRect.width, layout.collapsedRect.width)
        XCTAssertGreaterThan(layout.expandedRect.width, layout.peekRect.width)
        XCTAssertGreaterThan(layout.expandedRect.height, layout.peekRect.height)

        // Panel frame must enclose every island presentation state
        XCTAssertTrue(layout.panelFrame.contains(layout.collapsedRect))
        XCTAssertTrue(layout.panelFrame.contains(layout.collapsedWithActivityRect))
        XCTAssertTrue(layout.panelFrame.contains(layout.peekRect))
        XCTAssertTrue(layout.panelFrame.contains(layout.hudRect))
        XCTAssertTrue(layout.panelFrame.contains(layout.expandedRect))
    }

    func testFloatingPillLayoutPositionedBelowMenuBar() {
        let metrics = makeExternalDisplayMetrics()
        let layout = NotchGeometry.computeLayout(
            for: metrics,
            placementStyle: .automatic,
            islandScale: 1.0
        )

        XCTAssertEqual(layout.placement, .floatingPill)
        XCTAssertEqual(layout.hardwareNotchHeight, 0, accuracy: 0.001)
        XCTAssertEqual(layout.hardwareNotchWidth, 0, accuracy: 0.001)
        XCTAssertEqual(layout.peekRect.height, NotchGeometry.basePeekSize.height, accuracy: 1.0)
        XCTAssertEqual(layout.hudRect.height, NotchGeometry.baseHUDSize.height, accuracy: 1.0)
        XCTAssertEqual(layout.expandedRect.height, NotchGeometry.baseExpandedSize.height, accuracy: 1.0)
        let expectedTopY = metrics.visibleFrame.maxY - NotchGeometry.floatingPillTopMargin
        XCTAssertEqual(layout.floatingPillRect.maxY, expectedTopY, accuracy: 1.0)
        XCTAssertEqual(layout.collapsedRect, layout.floatingPillRect)
        XCTAssertEqual(layout.expandedRect.maxY, expectedTopY, accuracy: 1.0)
        XCTAssertEqual(layout.expandedRect.midX, metrics.frame.midX, accuracy: 1.0)
    }

    func testHardwareNotchMinimumSafeAreaInsetAndFloatingPillOverride() {
        let shortNotchMetrics = ScreenMetrics(
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 870),
            safeAreaTopInset: 30,
            auxiliaryTopLeftArea: CGRect(x: 0, y: 870, width: 635, height: 30),
            auxiliaryTopRightArea: CGRect(x: 805, y: 870, width: 635, height: 30)
        )

        let notchLayout = NotchGeometry.computeLayout(
            for: shortNotchMetrics,
            placementStyle: .automatic,
            islandScale: 1.0
        )
        XCTAssertEqual(notchLayout.hardwareNotchHeight, 34, accuracy: 0.001)
        XCTAssertEqual(notchLayout.hardwareNotchWidth, 185, accuracy: 0.001)
        XCTAssertEqual(
            notchLayout.expandedRect.height,
            NotchGeometry.baseExpandedSize.height + 34,
            accuracy: 1.0
        )

        let floatingOverride = NotchGeometry.computeLayout(
            for: shortNotchMetrics,
            placementStyle: .floatingPill,
            islandScale: 1.0
        )
        XCTAssertEqual(floatingOverride.placement, .floatingPill)
        XCTAssertEqual(floatingOverride.hardwareNotchHeight, 0, accuracy: 0.001)
        XCTAssertEqual(floatingOverride.hardwareNotchWidth, 0, accuracy: 0.001)
        XCTAssertEqual(
            floatingOverride.expandedRect.height,
            NotchGeometry.baseExpandedSize.height,
            accuracy: 1.0
        )
    }

    func testIslandScaleAdjustsDimensionsAndClampsExtremes() {
        let metrics = makeExternalDisplayMetrics()
        let normal = NotchGeometry.computeLayout(
            for: metrics,
            placementStyle: .floatingPill,
            islandScale: 1.0
        )
        let scaledUp = NotchGeometry.computeLayout(
            for: metrics,
            placementStyle: .floatingPill,
            islandScale: 1.25
        )
        let clampedLow = NotchGeometry.computeLayout(
            for: metrics,
            placementStyle: .floatingPill,
            islandScale: 0.1
        )
        let clampedHigh = NotchGeometry.computeLayout(
            for: metrics,
            placementStyle: .floatingPill,
            islandScale: 9.0
        )

        XCTAssertEqual(clampedLow.scale, NotchGeometry.minScale, accuracy: 0.001)
        XCTAssertEqual(clampedHigh.scale, NotchGeometry.maxScale, accuracy: 0.001)
        XCTAssertGreaterThan(scaledUp.expandedRect.width, normal.expandedRect.width)
        XCTAssertGreaterThan(scaledUp.floatingPillRect.width, normal.floatingPillRect.width)
        XCTAssertLessThan(clampedLow.expandedRect.width, normal.expandedRect.width)
    }

    func testHardwareNotchNeverShrinksBelowPhysicalCutoutWhenScaledDown() {
        let metrics = makeNotchScreenMetrics()
        let scaledDown = NotchGeometry.computeLayout(
            for: metrics,
            placementStyle: .hardwareNotch,
            islandScale: 0.75
        )

        XCTAssertGreaterThanOrEqual(scaledDown.collapsedRect.width, 180)
        XCTAssertGreaterThanOrEqual(scaledDown.collapsedRect.height, 37)
    }

    func testRectLookupByPresentationMode() {
        let layout = NotchGeometry.computeLayout(
            for: makeNotchScreenMetrics(),
            placementStyle: .automatic,
            islandScale: 1.0
        )

        XCTAssertEqual(layout.rect(for: .collapsed, hasLiveActivity: false), layout.collapsedRect)
        XCTAssertEqual(layout.rect(for: .collapsed, hasLiveActivity: true), layout.collapsedWithActivityRect)
        XCTAssertEqual(layout.rect(for: .peek), layout.peekRect)
        XCTAssertEqual(layout.rect(for: .hud), layout.hudRect)
        XCTAssertEqual(layout.rect(for: .expanded), layout.expandedRect)
    }
}
