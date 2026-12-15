import AppKit
import SwiftUI
import CoreAudio
import OpenNotchyCore

@MainActor
public struct MediaAudioDashboardView: View {
    @StateObject private var nowPlaying: NowPlayingService
    @StateObject private var lyrics: SyncedLyricsService
    @StateObject private var devices: AudioDeviceSwitcher
    @StateObject private var airPods: AirPodsManager
    @StateObject private var mixer: SoundMixerService
    @ObservedObject private var settings: SettingsStore
    @State private var floatingPlayer: NSPanel?

    public init(islandState: IslandState, settings: SettingsStore, nowPlayingService: NowPlayingService? = nil) {
        _settings = ObservedObject(wrappedValue: settings)
        _nowPlaying = StateObject(wrappedValue: nowPlayingService ?? NowPlayingService(islandState: islandState))
        _lyrics = StateObject(wrappedValue: SyncedLyricsService())
        _devices = StateObject(wrappedValue: AudioDeviceSwitcher())
        _airPods = StateObject(wrappedValue: AirPodsManager(islandState: islandState))
        _mixer = StateObject(wrappedValue: SoundMixerService())
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                NowPlayingCard(service: nowPlaying, popOut: showFloatingPlayer)
                Toggle("Synced Lyrics", isOn: $settings.enableSyncedLyrics)
                    .toggleStyle(.switch)
                if settings.enableSyncedLyrics { lyricsPanel }
                audioDevicesPanel
                SoundMixerView(service: mixer)
                Text("System-wide Now Playing works automatically with Apple Music, Spotify, browsers, and media apps.")
                    .font(.caption2).foregroundStyle(NotchTheme.tertiaryText)
            }.padding(16)
        }
        .foregroundStyle(NotchTheme.primaryText)
        .onAppear {
            if settings.enableNowPlaying { nowPlaying.start() }
            devices.start()
            airPods.hudEnabled = settings.enableAirPodsHUD
            airPods.start()
            mixer.start()
        }
        .onChange(of: settings.enableNowPlaying) { enabled in
            if enabled { nowPlaying.start() } else { nowPlaying.stop() }
        }
        .onChange(of: settings.enableAirPodsHUD) { airPods.hudEnabled = $0 }
        .task(id: lyricsRequestKey) {
            if settings.enableSyncedLyrics, let track = nowPlaying.track { await lyrics.fetchLyrics(for: track) }
            else { lyrics.clear() }
        }
    }

    private var lyricsRequestKey: String { "\(settings.enableSyncedLyrics):\(nowPlaying.track?.id ?? "")" }

    private var lyricsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Live Lyrics", systemImage: "text.quote").font(.headline)
            if lyrics.isLoading { ProgressView().controlSize(.small) }
            else if lyrics.lines.isEmpty {
                Text(lyrics.errorMessage ?? "Play a song to find synced lyrics.")
                    .font(.caption).foregroundStyle(NotchTheme.secondaryText)
            } else {
                let active = lyrics.activeLineIndex(at: nowPlaying.track?.position ?? 0)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                                Button {
                                    Task { await nowPlaying.seek(to: line.timestamp) }
                                } label: {
                                    Text(line.text.isEmpty ? "♪" : line.text)
                                        .font(index == active ? .headline : .subheadline)
                                        .foregroundStyle(index == active ? NotchTheme.primaryText : NotchTheme.tertiaryText)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.plain).id(index)
                            }
                        }
                    }.frame(height: 120)
                        .onChange(of: active) { index in
                            if let index { withAnimation { proxy.scrollTo(index, anchor: .center) } }
                        }
                }
            }
            Text("Lyrics by LRCLIB").font(.caption2).foregroundStyle(NotchTheme.tertiaryText)
        }.padding(12).notchGlassCard()
    }

    private var audioDevicesPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Audio Devices", systemImage: "hifispeaker.fill").font(.headline)
            Picker("Output", selection: Binding(get: { devices.defaultOutputID }, set: { devices.selectOutput($0) })) {
                Text("Select output").tag(AudioDeviceID(0))
                ForEach(devices.outputDevices) { Text($0.name).tag($0.id) }
            }
            Picker("Input", selection: Binding(get: { devices.defaultInputID }, set: { devices.selectInput($0) })) {
                Text("Select input").tag(AudioDeviceID(0))
                ForEach(devices.inputDevices) { Text($0.name).tag($0.id) }
            }
            ForEach(airPods.headphones) { item in
                HStack {
                    Image(systemName: "airpodspro").foregroundStyle(NotchTheme.accentGreen)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.subheadline)
                        Text(item.battery.summary).font(.caption2).foregroundStyle(NotchTheme.secondaryText)
                    }
                    Spacer()
                    Text("Connected").font(.caption2).foregroundStyle(NotchTheme.accentGreen)
                }
            }
            if let error = devices.errorMessage {
                Text(error).font(.caption).foregroundStyle(NotchTheme.accentOrange)
            }
        }.padding(12).notchGlassCard()
    }

    private func showFloatingPlayer() {
        if let floatingPlayer { floatingPlayer.makeKeyAndOrderFront(nil); return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 210),
                            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "OpenNotchy · Now Playing"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: NowPlayingCard(service: nowPlaying)
            .padding(16).frame(width: 380).background(Color.black).preferredColorScheme(.dark))
        panel.center()
        panel.orderFrontRegardless()
        floatingPlayer = panel
    }
}

@MainActor
public struct NowPlayingCard: View {
    @ObservedObject private var service: NowPlayingService
    private let popOut: (() -> Void)?
    @State private var scrubPosition = 0.0
    @State private var isScrubbing = false
    public init(service: NowPlayingService, popOut: (() -> Void)? = nil) {
        self.service = service; self.popOut = popOut
    }

    public var body: some View {
        VStack(spacing: 12) {
            if let track = service.track {
                HStack(spacing: 12) {
                    artwork(track).frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.headline).lineLimit(1)
                        Text(track.artist.isEmpty ? track.displaySourceName : track.artist)
                            .font(.caption).foregroundStyle(NotchTheme.secondaryText).lineLimit(1)
                        Text(track.album).font(.caption2).foregroundStyle(NotchTheme.tertiaryText).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: !(service.track?.isPlaying ?? false))) { timeline in
                        let heights = AudioVisualizerModel.barHeights(
                            at: timeline.date.timeIntervalSinceReferenceDate,
                            isPlaying: service.track?.isPlaying ?? false
                        )
                        HStack(alignment: .center, spacing: 2) {
                            ForEach(0..<5, id: \.self) { index in
                                Capsule().fill(NotchTheme.accentGreen)
                                    .frame(width: 3, height: CGFloat(heights[index]) * 22)
                            }
                        }.frame(width: 24, height: 24)
                    }
                    if let popOut {
                        Button(action: popOut) { Image(systemName: "pip.enter") }
                            .buttonStyle(.plain).help("Open floating player")
                    }
                }
                VStack(spacing: 3) {
                    Slider(value: Binding(get: { isScrubbing ? scrubPosition : min(track.position, max(1, track.duration)) },
                                          set: { scrubPosition = $0 }),
                           in: 0...max(1, track.duration), onEditingChanged: { editing in
                        if editing { scrubPosition = track.position }
                        isScrubbing = editing
                        if !editing { Task { await service.seek(to: scrubPosition) } }
                    }).disabled(track.duration <= 0)
                    HStack {
                        Text(PlaybackTime.format(isScrubbing ? scrubPosition : track.position))
                        Spacer()
                        Text(PlaybackTime.format(track.duration))
                    }.font(.caption2.monospacedDigit()).foregroundStyle(NotchTheme.tertiaryText)
                }
                HStack(spacing: 18) {
                    if track.source == .music || track.source == .spotify {
                        control("shuffle", active: track.isShuffled) { await service.toggleShuffle() }
                    }
                    control("backward.fill") { await service.previous() }
                    control(track.isPlaying ? "pause.fill" : "play.fill", large: true) { await service.togglePlayPause() }
                    control("forward.fill") { await service.next() }
                    if track.source == .music || track.source == .spotify {
                        control(track.repeatMode == .one ? "repeat.1" : "repeat", active: track.repeatMode != .off) { await service.cycleRepeat() }
                    }
                    if track.source == .music {
                        control(track.isFavorite ? "star.fill" : "star", active: track.isFavorite) { await service.toggleFavorite() }
                    }
                }
            } else {
                Label("Nothing playing", systemImage: "music.note").font(.headline)
                Text("Play Music, Spotify, or a video in your browser.").font(.caption)
                    .foregroundStyle(NotchTheme.secondaryText)
            }
            if let error = service.errorMessage {
                Text(error).font(.caption2).foregroundStyle(NotchTheme.accentOrange).lineLimit(3)
            }
        }.padding(12).notchGlassCard()
    }

    private func control(_ icon: String, active: Bool = false, large: Bool = false,
                         action: @escaping @MainActor () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: icon).font(large ? .title2 : .body)
                .foregroundStyle(active ? NotchTheme.accentGreen : NotchTheme.primaryText)
                .frame(minWidth: 18, minHeight: 24)
        }.buttonStyle(.plain).accessibilityLabel(icon.replacingOccurrences(of: ".fill", with: ""))
    }

    @ViewBuilder private func artwork(_ track: NowPlayingTrack) -> some View {
        if let data = track.artworkData, let image = NSImage(data: data) {
            Image(nsImage: image).resizable().scaledToFill()
        } else if let url = track.artworkURL {
            if url.isFileURL, let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { artworkPlaceholder }
            }
        } else { artworkPlaceholder }
    }
    private var artworkPlaceholder: some View {
        ZStack {
            LinearGradient(colors: [NotchTheme.accentPurple.opacity(0.5), NotchTheme.accentBlue.opacity(0.3)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note").font(.title2)
        }
    }
}

@MainActor
public struct SoundMixerView: View {
    @ObservedObject private var service: SoundMixerService
    public init(service: SoundMixerService) { self.service = service }
    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("App Sound Mixer", systemImage: "slider.horizontal.3").font(.headline)
                Spacer()
                Toggle("Enable mixing", isOn: Binding(get: { service.isEnabled }, set: { service.setEnabled($0) }))
                    .labelsHidden().toggleStyle(.switch).disabled(!service.isSupported)
            }
            Text(service.availabilityMessage).font(.caption2).foregroundStyle(NotchTheme.secondaryText)
            if service.sessions.isEmpty {
                Text("Open an audio app to see its controls.").font(.caption).foregroundStyle(NotchTheme.tertiaryText)
            }
            ForEach(service.sessions) { session in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(session.name).font(.subheadline)
                        if session.isProcessing {
                            Circle().fill(NotchTheme.accentGreen).frame(width: 5, height: 5)
                        }
                        Spacer()
                        Text("\(Int(session.volume * 100))%").font(.caption.monospacedDigit())
                        Button {
                            service.setMuted(!session.isMuted, for: session.id)
                        } label: { Image(systemName: session.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") }
                            .buttonStyle(.plain).help(session.isMuted ? "Unmute" : "Mute")
                    }
                    Slider(value: Binding(get: { session.volume }, set: { service.setVolume($0, for: session.id) }), in: 0...1.5)
                    DisclosureGroup("Equalizer") {
                        VStack(spacing: 4) {
                            eqSlider("Bass", value: session.equalizer.bass, session: session, keyPath: \.bass)
                            eqSlider("Mid", value: session.equalizer.mid, session: session, keyPath: \.mid)
                            eqSlider("Treble", value: session.equalizer.treble, session: session, keyPath: \.treble)
                        }
                    }.font(.caption)
                }.disabled(!service.isSupported || !service.isEnabled)
                Divider().overlay(NotchTheme.glassBorder)
            }
            if let error = service.errorMessage {
                Text(error).font(.caption2).foregroundStyle(NotchTheme.accentOrange)
            }
        }.padding(12).notchGlassCard()
    }

    private func eqSlider(_ title: String, value: Double, session: AppAudioSession,
                          keyPath: WritableKeyPath<ThreeBandEQ, Double>) -> some View {
        HStack {
            Text(title).frame(width: 40, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { newValue in
                var eq = service.sessions.first(where: { $0.id == session.id })?.equalizer ?? session.equalizer
                eq[keyPath: keyPath] = newValue
                service.setEqualizer(eq, for: session.id)
            }), in: -12...12, step: 0.5)
            Text("\(value, specifier: "%+.1f") dB").font(.caption2.monospacedDigit()).frame(width: 54)
        }
    }
}
