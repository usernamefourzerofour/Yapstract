import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var connection = Connection.shared
    @State private var library = Library.shared
    @State private var size: Int64 = 0
    @State private var export: URL?
    @State private var confirmsRemoval = false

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
                Section {
                    Picker("Remove automatically", selection: $library.cleanup) {
                        ForEach(AudioFiles.Cleanup.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    LabeledContent("Space used", value: size, format: .byteCount(style: .file))
                    Button("Remove all downloads", role: .destructive) { confirmsRemoval = true }
                        .disabled(size == 0)
                        .confirmationDialog("Remove all downloads?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) {
                                library.removeAllAudio()
                                size = AudioFiles.size
                            }
                        }
                } header: {
                    Text("Downloaded episodes")
                } footer: {
                    Text("Summaries and transcripts stay, and you can still play the episodes over the internet. Audio that is waiting for a summary is kept until it is ready. Saved and queued episodes are only removed automatically once you have played them.")
                }
                .listRowBackground(Theme.bubble)
                if let export {
                    Section {
                        ShareLink("Export podcasts", item: export)
                    } header: {
                        Text("Your podcasts")
                    } footer: {
                        Text("An OPML file with the feeds you follow. Other podcast apps can import it, and so can Yapstract.")
                    }
                    .listRowBackground(Theme.bubble)
                }
            }
            .onAppear {
                size = AudioFiles.size
                export = library.exportFile()
            }
            .onChange(of: library.cleanup) { size = AudioFiles.size }
            .page()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
