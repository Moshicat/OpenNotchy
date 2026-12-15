import SwiftUI
import AppKit
import OpenNotchyCore

@MainActor
final class OpenNotchyAppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = AppCoordinator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        coordinator.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }
}

@main
struct OpenNotchyApp: App {
    @NSApplicationDelegateAdaptor(OpenNotchyAppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("OpenNotchy", systemImage: "menubar.dock.rectangle") {
            Button("Toggle Dynamic Island") {
                appDelegate.coordinator.toggleIsland()
            }
            Divider()
            ForEach(NotchTab.allCases) { tab in
                Button {
                    appDelegate.coordinator.openTab(tab)
                } label: {
                    Label(tab.title, systemImage: tab.systemImage)
                }
            }
            Divider()
            Button("Quit OpenNotchy") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }
}
