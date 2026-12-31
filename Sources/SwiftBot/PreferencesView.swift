import SwiftUI

struct PreferencesView: View {
    @EnvironmentObject var app: AppModel

    static let generalTab = 0
    static let updatesTab = 1
    static let speechTab = 2
    static let advancedTab = 3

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

                AdvancedPreferencesView(access: app.managementAccess)
                    .tabItem {
                        Label("Advanced", systemImage: "gearshape.2")
                    }
                    .tag(Self.advancedTab)
            }
            // A tab saved by an older build (SwiftMesh, Web UI, …) no longer exists.
            .onAppear {
                if ![Self.generalTab, Self.speechTab, Self.updatesTab, Self.advancedTab].contains(selectedTab) {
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

    var body: some View {
        SettingsForm {
            Section {
                if speech.installed {
                    Toggle("Use Kokoro on this Mac", isOn: Binding(
                        get: { speech.enabled }, set: { speech.setEnabled($0) }
                    ))
                    LabeledContent("Installed", value: "\(KokoroVoice.voices.count) English voices · 110 MB")
                    SettingsSecondaryText(speech.enabled
                        ? "Choose voices, adjust blends and preview speech in the WebUI under Announcer."
                        : "The pack stays on this Mac. Announcer uses a system voice while Kokoro is off.")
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
                    SettingsSecondaryText("Add \(KokoroVoice.voices.count) English voices for Announcer. Speech is generated on this Mac without sending messages to a speech provider.")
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
                                speech.remove()
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Frees about 110 MB. Channels using Kokoro will use a system voice. Their saved selections are kept.")
                        }
                }
            }
        }
    }
}
