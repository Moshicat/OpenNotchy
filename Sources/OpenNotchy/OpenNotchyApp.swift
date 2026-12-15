import SwiftUI
import AppKit
import OpenNotchyCore
import IslandShell
import MediaAudioModule
import ProductivityModule
import DevAIToolsModule
import FaceUnlockModule

@main
struct OpenNotchyApp: App {
    @StateObject private var islandState = IslandState()
    @StateObject private var settingsStore = SettingsStore()

    var body: some Scene {
        MenuBarExtra("OpenNotchy", systemImage: "menubar.dock.rectangle") {
            Button("Toggle Island") {
                if islandState.mode == .expanded {
                    islandState.collapse(force: true)
                } else {
                    islandState.expand()
                }
            }
            Divider()
            Button("Quit OpenNotchy") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
