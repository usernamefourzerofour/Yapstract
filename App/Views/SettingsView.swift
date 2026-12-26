import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var connection = Connection.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Use cellular data", isOn: $connection.usesCellularData)
                } header: {
                    Text("Automatic downloads")
                } footer: {
                    Text("When this is off, new episodes wait for Wi-Fi. An hour of audio is often 50 MB or more. Playing an episode, or downloading it yourself, always uses the connection you have.")
                }
                .listRowBackground(Theme.bubble)
            }
            .page()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
