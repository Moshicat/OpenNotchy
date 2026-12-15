import AppKit

/// Borderless, non-activating floating NSPanel anchored above the macOS menu bar for the Dynamic Island.
@MainActor
public final class NotchPanel: NSPanel {
    /// Controls whether the panel may become key window (enabled only when expanded for interactive controls).
    public var allowsKeyStatus: Bool = false

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
        animationBehavior = .none
    }

    override public var canBecomeKey: Bool {
        allowsKeyStatus
    }

    override public var canBecomeMain: Bool {
        false
    }
}
