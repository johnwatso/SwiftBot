import SwiftUI

/// Ruru is the entry point for connecting this Mac to the guarded service.
struct MeshPreferencesView: View {
    var body: some View {
        SettingsForm {
            MeshWitnessPreferencesSection()

            Section("Running on multiple Macs") {
                Text("Create a service on the configured Mac. On a second Mac, choose Join Service and approve encrypted sync in Ruru. Both Macs connect out to the same authority.")
                Text("Use Ruru to choose priority, switch Macs, or stop the service everywhere. Without a valid lease a managed Mac stays passive.")
            }
        }
    }
}
