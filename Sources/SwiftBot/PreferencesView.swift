import SwiftUI
import AVFoundation

struct PreferencesView: View {
    @EnvironmentObject var app: AppModel

    static let generalTab = 0
    static let updatesTab = 1
    static let speechTab = 2

    // Persist selected tab to fix toolbar rendering issues
    @AppStorage("swiftbot.preferences.selectedTab")
    private var selectedTab = 0

    var body: some View {
        Group {
            // App-level preferences only. Each service's settings (Web
            // Interface, Discord, SwiftMesh, Integrations) live on its own page in
            // the main window's sidebar.
            TabView(selection: $selectedTab) {
                GeneralPreferencesView()
                    .tabItem {
                        Label("General", systemImage: "gearshape")
                    }
                    .tag(Self.generalTab)

                SpeechPreferencesView(speech: .shared)
                    .tabItem {
                        Label("Speech", systemImage: "waveform")
                    }
                    .tag(Self.speechTab)

                UpdatesPreferencesView()
                    .tabItem {
                        Label("Updates", systemImage: "arrow.clockwise.circle")
                    }
                    .tag(Self.updatesTab)
            }
            // A tab saved by an older build (SwiftMesh, Web UI, …) no longer exists.
            .onAppear {
                if ![Self.generalTab, Self.speechTab, Self.updatesTab].contains(selectedTab) {
                    selectedTab = Self.generalTab
                }
            }
            .padding(.top, -2)
            .autosavesPreferences(for: app)
        }
        // A fixed, compact height keeps the window from resizing between
        // tabs; each tab's form scrolls when it needs more room. Matches Otter.
        .frame(width: 520, height: 360, alignment: .top)
    }
}

private struct PreferencesAutosaveModifier: ViewModifier {
    @ObservedObject var app: AppModel
    @State private var lastSnapshot: AppPreferencesSnapshot?

    func body(content: Content) -> some View {
        let snapshot = app.createPreferencesSnapshot()

        content
            .task(id: snapshot) {
                guard lastSnapshot != nil else {
                    lastSnapshot = snapshot
                    return
                }

                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }

                lastSnapshot = snapshot
                app.saveSettings()
            }
    }
}

extension View {
    func autosavesPreferences(for app: AppModel) -> some View {
        modifier(PreferencesAutosaveModifier(app: app))
    }
}

struct SpeechPreferencesView: View {
    @ObservedObject var speech: KokoroSpeech
    @State private var confirmRemoval = false
    @State private var preview = SpeechPreview()

    var body: some View {
        SettingsForm {
            Section {
                if speech.installed {
                    Toggle("Use Kokoro on this Mac", isOn: Binding(
                        get: { speech.enabled }, set: { speech.setEnabled($0) }
                    ))
                    if speech.enabled {
                        Picker("Default voice", selection: Binding(
                            get: { speech.defaultVoice }, set: { speech.choose($0) }
                        )) {
                            ForEach(KokoroVoice.voices, id: \.self) { name in
                                Text(KokoroVoice.label(name)).tag(name)
                            }
                        }
                        .pickerStyle(.menu)
                        Button {
                            if preview.active { preview.stop() } else { preview.start(speech) }
                        } label: {
                            Label(preview.active ? "Stop Preview" : "Preview on This Mac",
                                  systemImage: preview.active ? "stop.fill" : "play.fill")
                        }
                        .settingsActionButton()
                        if let failure = preview.failure { SettingsSecondaryText(failure, tint: .red) }
                        SettingsSecondaryText("Auto uses this voice unless a specific voice is set. Choose a different voice for each channel in the WebUI under Announcer.")
                    } else {
                        SettingsSecondaryText("The pack stays on this Mac. Announcer uses your existing voices while Kokoro is off.")
                    }
                } else if speech.installing {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Installing Kokoro…")
                        Spacer()
                        Button("Cancel") { speech.cancelInstall() }
                    }
                } else if speech.needsRemoval {
                    SettingsSecondaryText("The voice pack is incomplete. Remove it before installing again.")
                } else {
                    SettingsSecondaryText("Add seven English voices for Announcer. Speech is generated on this Mac without sending messages to a speech provider.")
                    Button {
                        speech.install()
                    } label: {
                        Label("Download & Enable (103 MB)", systemImage: "arrow.down.circle")
                    }
                    .settingsActionButton()
                    SettingsSecondaryText("Downloads the pack from GitHub. Uses about 110 MB once installed. You can turn it off or remove it at any time.")
                }
                if let message = speech.message { SettingsSecondaryText(message, tint: .red) }
            } header: {
                Text("Kokoro for Announcer")
            }
            if speech.installed || speech.needsRemoval {
                Section {
                    Button("Remove Voice Pack…", role: .destructive) { confirmRemoval = true }
                        .settingsActionButton()
                        .confirmationDialog("Remove Kokoro from this Mac?", isPresented: $confirmRemoval, titleVisibility: .visible) {
                            Button("Remove Voice Pack", role: .destructive) {
                                preview.stop()
                                speech.remove()
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Frees about 110 MB. Channels using Kokoro will use a system voice. Their saved selections are kept.")
                        }
                }
            }
        }
        .onChange(of: speech.enabled) { preview.stop() }
        .onChange(of: speech.defaultVoice) { preview.stop() }
        .onDisappear { preview.stop() }
    }
}

@MainActor @Observable
private final class SpeechPreview {
    private var engine: AVAudioEngine?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private(set) var failure: String?
    var active: Bool { task != nil }

    func start(_ speech: KokoroSpeech) {
        stop()
        let id = generation
        let voice = speech.defaultVoice
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let data = try await speech.samples(text: VoiceTTSSource.previewSentence, voice: voice)
                try Task.checkCancellation()
                let pcm = try VoiceTTSSource.kokoroPCM(data)
                let output = AVAudioEngine()
                let player = AVAudioPlayerNode()
                output.attach(player)
                output.connect(player, to: output.mainMixerNode, format: pcm.format)
                try output.start()
                engine = output
                player.scheduleBuffer(pcm, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
                    Task { @MainActor in
                        if self?.generation == id { self?.stop() }
                    }
                }
                player.play()
            } catch {
                guard id == generation else { return }
                stop()
                failure = "Couldn’t preview this voice. Check the audio output and try again."
            }
        }
    }

    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        engine?.stop()
        engine = nil
        failure = nil
    }
}
