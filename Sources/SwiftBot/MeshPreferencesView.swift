import SwiftUI

/// Ruru is the entry point for connecting this Mac to the guarded service.
struct MeshPreferencesView: View {
    var body: some View {
        SettingsForm {
            MeshWitnessPreferencesSection()

            Section("Running on multiple Macs") {
                Text("Create a managed service on the configured Mac. On the new Mac, choose Join as Backup. In the active Primary’s WebUI, open SwiftMesh → Add Backup to handle pairing and approval.")
                Text("Use Ruru to choose priority, switch Macs, or stop the service everywhere. Without a valid lease a managed Mac stays passive.")
            }
        }
    }
}
