import SwiftUI
import AppKit
import RecordingsKit

/// Host-side folder management; browsing and playback stay in the Web Interface.
/// Artwork lives in `Services/RecordingArtworkService.swift`; folder checks in
/// `Services/RecordingSourceScanner.swift`.
struct RecordingsPage: View {
    @EnvironmentObject private var app: AppModel
    @State private var library: MediaLibraryPayload?
    @State private var isScanning = false
    @State private var scanGeneration = 0
    @State private var folderStatuses: [UUID: String] = [:]

    var body: some View {
        ConsoleSettingsPage(title: "Recordings", subtitle: "Recording folders and playback copies on this Mac.") {
            HStack(spacing: 12) {
                Button(isScanning ? "Scanning…" : "Refresh", systemImage: "arrow.clockwise") {
                    Task { await refresh(force: true) }
                }
                .buttonStyle(.glass)
                .disabled(isScanning)
                Button("Open Web Interface", systemImage: "arrow.up.forward.app") { app.launchAdminWebUI() }
                    .buttonStyle(.glassProminent)
                    .disabled(!app.settings.adminWebUI.enabled)
            }
        } summary: {
            ServiceSummaryCard(
                title: "Local Library",
                symbol: "video.fill",
                health: libraryHealth.health,
                summary: libraryHealth.summary,
                detail: libraryHealth.detail,
                facts: [
                    ("Folders", String(app.localRecordingSources.count)),
                    ("Enabled", String(app.localRecordingSources.filter(\.isEnabled).count)),
                    ("Indexed Recordings", library.map { String($0.items.count) } ?? "—"),
                    ("Last Scan", library?.generatedAt.formatted(date: .omitted, time: .shortened) ?? "—")
                ]
            )
        } content: {
            SettingsForm {
                RecordingSharingSection()
                LocalRecordingsPreferencesSection(folderStatuses: folderStatuses)
            }
        }
        .task(id: app.localRecordingSources) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    private var libraryHealth: (health: ServiceHealth, summary: String, detail: String) {
        let enabled = app.localRecordingSources.filter(\.isEnabled)
        if app.localRecordingSources.isEmpty {
            return (.disabled, "No Folders", "Add a recording folder below. Browse and play recordings in the Web Interface.")
        }
        if enabled.isEmpty {
            return (.disabled, "Off", "Every folder is turned off.")
        }
        let unavailable = enabled.filter { folderStatuses[$0.id]?.hasPrefix("Unavailable") == true }
        if !unavailable.isEmpty {
            let names = unavailable.map { $0.name.isEmpty ? $0.normalizedRootPath : $0.name }
            return (.warning, "Folder Unavailable", "Check the path, volume, or access for: \(names.joined(separator: ", ")).")
        }
        if isScanning && library == nil {
            return (.pending, "Scanning", "Indexing recording folders on this Mac.")
        }
        return (.healthy, "Ready", "Browse and play recordings in the Web Interface.")
    }

    private func refresh(force: Bool = false) async {
        // A cancelled scan must not clear the spinner of the scan replacing it.
        scanGeneration += 1
        let generation = scanGeneration
        isScanning = true
        defer { if generation == scanGeneration { isScanning = false } }
        let statuses = await RecordingSourceScanner.statuses(for: app.localRecordingSources)
        guard !Task.isCancelled else { return }
        folderStatuses = statuses
        if force { await app.mediaLibraryIndexer.invalidate() }
        let snapshot = await app.localMediaLibrarySnapshot()
        guard !Task.isCancelled else { return }
        library = snapshot
    }
}

/// The local choice is reviewed in SwiftBot, including after a WebUI handoff.
struct RecordingPairingOptions: View {
    @EnvironmentObject private var app: AppModel
    @Binding var enabled: Bool
    var ruruAvailable = true
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "play.rectangle").font(.title3).foregroundStyle(.secondary)
                Toggle(isOn: $enabled) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Share this Mac’s recordings").font(.body.weight(.medium))
                        Text("Include its library in the combined Recordings view.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .accessibilityLabel("Share this Mac’s recordings")
                .accessibilityHint("Include its library in the combined Recordings view.")
            }
            if enabled {
                Divider()
                if !ruruAvailable {
                    Text("Requires Ruru. Your sharing choice is saved on this Mac; connect Ruru in SwiftMesh when ready.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else if let origin = RecordingDirectoryClient.origin(app.localMeshPublicAddress) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("This Mac’s website").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(origin).font(.callout).textSelection(.enabled)
                    }
                    Text("Your Ruru operator approves this website once. Recordings stay available while this Mac is on Fail Over.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("After pairing, set up this Mac’s website in Web Interface and choose its recording folders. SwiftBot sends the website to your Ruru operator for approval.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).consoleSurface(cornerRadius: 16)
    }
}

private struct RecordingSharingSection: View {
    @EnvironmentObject private var app: AppModel
    @State private var enabled = false
    @State private var saving = false

    var body: some View {
        Section {
            Toggle("Combine recording libraries through Ruru", isOn: $enabled)
                .disabled(saving)
            Text("Show recordings from every sharing Mac in one Web Interface. "
                 + "This Mac can serve recordings while its bot is on Fail Over. "
                 + "Ruru carries library locations; video stays on the SwiftBot servers.")
                .font(.callout)
                .foregroundStyle(.secondary)
            ConsoleSettingRow(title: "Coordination", symbol: "point.3.connected.trianglepath.dotted",
                              subtitle: app.recordingCoordinationStatus)
            HStack {
                Text("Pair each Mac with the same Ruru service. This Mac sends its configured HTTPS website to Ruru for approval.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(saving ? "Saving…" : "Save") {
                    saving = true
                    Task {
                        if !(await app.setRecordingSharingEnabled(enabled)) {
                            enabled = app.mediaLibrarySettings.sharedLibraryEnabled
                        }
                        saving = false
                    }
                }
                .disabled(saving || enabled == app.mediaLibrarySettings.sharedLibraryEnabled)
            }
        } header: {
            Text("Shared Library")
        }
        .onAppear { enabled = app.mediaLibrarySettings.sharedLibraryEnabled }
    }
}

struct LocalRecordingsPreferencesSection: View {
    @EnvironmentObject private var app: AppModel
    var folderStatuses: [UUID: String] = [:]

    /// Asks for the folder first, so a new row never starts out blank.
    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Add Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        app.mediaLibrarySettings.sources.append(
            MediaLibrarySource(name: url.lastPathComponent, rootPath: url.path)
        )
    }

    private func sourceBinding(for source: MediaLibrarySource) -> Binding<MediaLibrarySource> {
        Binding(
            get: { app.mediaLibrarySettings.sources.first { $0.id == source.id } ?? source },
            set: { newValue in
                guard let index = app.mediaLibrarySettings.sources.firstIndex(where: { $0.id == source.id }) else { return }
                app.mediaLibrarySettings.sources[index] = newValue
            }
        )
    }

    var body: some View {
        Section {
            if app.localRecordingSources.isEmpty {
                ConsoleSettingRow(title: "No folders yet", symbol: "folder", subtitle: "Add the folder your recordings are saved to.")
            }

            // Bind rows by ID, not array position, so removing a folder can't
            // leave another row pointing at a stale index.
            ForEach(app.localRecordingSources) { source in
                RecordingSourceRow(source: sourceBinding(for: source), status: folderStatuses[source.id]) {
                    app.mediaLibrarySettings.sources.removeAll { $0.id == source.id }
                }
            }

            HStack {
                Spacer()
                Button("Add Folder…", systemImage: "plus") { addFolder() }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        } header: {
            Text("Folders")
        }
        Section {
            Toggle(isOn: $app.mediaLibrarySettings.fastStartOptimizationEnabled) {
                Text("Fast Start Copies")
                Text("Create optimized MP4 copies for smoother playback. Original recordings are kept.")
            }
            if app.mediaLibrarySettings.fastStartOptimizationEnabled {
                RecordingFastStartFolderRow(path: $app.mediaLibrarySettings.fastStartOutputPath)
            }
        } header: {
            Text("Playback Copies")
        }
    }
}

private struct RecordingFastStartFolderRow: View {
    @Binding var path: String

    var body: some View {
        ConsoleSettingRow(title: "Fast Start Folder", symbol: "folder") {
            HStack(spacing: 8) {
                TextField("~/Movies/SwiftBot Fast Start", text: $path)
                    .textFieldStyle(.plain)
                    .font(.subheadline)

                Button {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.canCreateDirectories = true
                    panel.allowsMultipleSelection = false
                    panel.prompt = "Choose"
                    if panel.runModal() == .OK, let url = panel.url {
                        path = url.path
                    }
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .buttonStyle(.borderless)
                .help("Choose folder")
                .accessibilityLabel("Choose Fast Start output folder")
            }
        }
    }
}

private struct RecordingSourceRow: View {
    @Binding var source: MediaLibrarySource
    var status: String?
    let onDelete: () -> Void

    private var isUnavailable: Bool { status?.hasPrefix("Unavailable") == true }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: isUnavailable ? "exclamationmark.triangle" : "folder")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isUnavailable ? Color.orange : Color.secondary)
                .frame(width: 30, height: 30)
                .background(.primary.opacity(0.05), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                TextField("Folder name", text: $source.name)
                    .textFieldStyle(.plain)
                    .font(.body.weight(.medium))
                Text(source.normalizedRootPath.isEmpty ? "No folder chosen" : source.normalizedRootPath)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(source.normalizedRootPath)
                    .textSelection(.enabled)
                if let status, status != "Available", status != "Disabled" {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(isUnavailable ? Color.orange : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 16)

            Button("Change…") { chooseFolder() }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .accessibilityLabel("Choose folder for \(source.name)")

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove folder")
            .accessibilityLabel("Remove folder \(source.name)")

            ConsoleRowSwitch(title: "Enable recording folder \(source.name)", isOn: $source.isEnabled)
        }
        .frame(minHeight: 32)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if !source.normalizedRootPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: source.normalizedRootPath, isDirectory: true)
        }
        if panel.runModal() == .OK, let url = panel.url {
            source.rootPath = url.path
        }
    }
}
