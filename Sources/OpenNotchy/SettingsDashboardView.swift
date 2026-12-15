import SwiftUI
import OpenNotchyCore
import IslandShell

struct SettingsDashboardView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var hudMonitor: SystemHUDMonitor
    var onLayoutChanged: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                appearanceSection
                featuresSection
                integrationsSection
                hudTestSection
                footerSection
            }
            .padding(10)
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Island Appearance")
                .font(.caption.weight(.semibold))
                .foregroundColor(NotchTheme.secondaryText)

            Picker("Placement", selection: $settings.placementStyle) {
                ForEach(IslandPlacementStyle.allCases, id: \.self) { style in
                    Text(style.label).tag(style)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: settings.placementStyle) { _ in
                onLayoutChanged()
            }

            Toggle("Liquid Glass Effect", isOn: $settings.liquidGlassEnabled)
                .font(.caption)
                .foregroundColor(NotchTheme.primaryText)

            HStack {
                Text("Hover Peek Delay")
                    .font(.caption)
                    .foregroundColor(NotchTheme.primaryText)
                Spacer()
                Text("\(settings.hoverTriggerDelayMs) ms")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(NotchTheme.secondaryText)
            }
            Slider(
                value: Binding(
                    get: { Double(settings.hoverTriggerDelayMs) },
                    set: { settings.hoverTriggerDelayMs = Int($0) }
                ),
                in: 0...300,
                step: 10
            )

            HStack {
                Text("Island Scale")
                    .font(.caption)
                    .foregroundColor(NotchTheme.primaryText)
                Spacer()
                Text(String(format: "%.2fx", settings.islandScale))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(NotchTheme.secondaryText)
            }
            Slider(value: $settings.islandScale, in: 0.85...1.25, step: 0.05)
                .onChange(of: settings.islandScale) { _ in
                    onLayoutChanged()
                }
        }
        .padding(10)
        .notchGlassCard()
    }

    private var featuresSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Modules & HUDs")
                .font(.caption.weight(.semibold))
                .foregroundColor(NotchTheme.secondaryText)

            Toggle("System HUDs (Volume, Brightness, Battery)", isOn: $settings.enableSystemHUDs)
            Toggle("Now Playing Media Controls", isOn: $settings.enableNowPlaying)
            Toggle("Time-Synced Lyrics (LRCLIB)", isOn: $settings.enableSyncedLyrics)
            Toggle("AirPods Connection HUD", isOn: $settings.enableAirPodsHUD)
            Toggle("On-Device Face Unlock", isOn: $settings.enableFaceUnlock)
        }
        .font(.caption)
        .foregroundColor(NotchTheme.primaryText)
        .padding(10)
        .notchGlassCard()
    }

    private var integrationsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Weather & Agent Hooks")
                .font(.caption.weight(.semibold))
                .foregroundColor(NotchTheme.secondaryText)

            HStack {
                Text("Weather City")
                    .font(.caption)
                    .foregroundColor(NotchTheme.primaryText)
                TextField("San Francisco", text: $settings.weatherCity)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
            }

            Toggle("Use Fahrenheit (°F)", isOn: $settings.useFahrenheit)
                .font(.caption)
                .foregroundColor(NotchTheme.primaryText)

            HStack {
                Text("Agent Approvals Port")
                    .font(.caption)
                    .foregroundColor(NotchTheme.primaryText)
                Spacer()
                TextField(
                    "47291",
                    value: $settings.agentApprovalsPort,
                    format: .number.grouping(.never)
                )
                .textFieldStyle(.roundedBorder)
                .frame(width: 80)
                .font(.caption.monospacedDigit())
            }
        }
        .padding(10)
        .notchGlassCard()
    }

    private var hudTestSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preview HUDs")
                .font(.caption.weight(.semibold))
                .foregroundColor(NotchTheme.secondaryText)

            HStack(spacing: 8) {
                Button("Volume") {
                    hudMonitor.triggerVolumeHUD(level: 0.72)
                }
                Button("Brightness") {
                    hudMonitor.triggerBrightnessHUD(level: 0.85)
                }
                Button("Battery") {
                    hudMonitor.triggerBatteryHUD(percentage: 88, isCharging: true, isPluggedIn: true)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(10)
        .notchGlassCard()
    }

    private var footerSection: some View {
        HStack {
            Text("OpenNotchy · MIT Open Source")
                .font(.caption2)
                .foregroundColor(NotchTheme.tertiaryText)
            Spacer()
            Button("Reset Defaults") {
                settings.resetDefaults()
                onLayoutChanged()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundColor(NotchTheme.accentOrange)
        }
        .padding(.horizontal, 4)
    }
}
