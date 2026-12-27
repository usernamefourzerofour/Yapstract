import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var connection = Connection.shared
    @State private var library = Library.shared
    @State private var power = Power.shared
    @State private var size: Int64 = 0
    @State private var export: URL?
    @State private var confirmsRemoval = false
    @State private var backup = CloudBackup.shared
    @State private var isRestoring = false
    @State private var confirmsDeletion = false
    @Query private var podcasts: [Podcast]

    /// In the copy in iCloud, but not in the library.
    private var missing: [CloudBackup.Show] {
        let known = Set(podcasts.map(\.feedURL))
        return backup.shows.filter { !known.contains($0.feedURL) }
    }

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
                    Toggle("Only when charging", isOn: $power.onlyWhenCharging)
                } header: {
                    Text("Summaries")
                } footer: {
                    Text("Transcribing and summarising happen on this iPhone and use battery. They always pause in Low Power Mode. While charging, up to three episodes are worked on at once. An episode you start yourself runs right away.")
                }
                .listRowBackground(Theme.bubble)
                Section {
                    Picker("Show", selection: $library.timestamps) {
                        ForEach(Library.Timestamps.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                } header: {
                    Text("Chapters")
                } footer: {
                    Text("For episodes where the podcast has its own chapters. Both puts them in one list with Yapstract's key points, which have a yellow time. The player always uses the podcast's.")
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
                Section {
                    Toggle("Back up to iCloud", isOn: $backup.isOn)
                    if !missing.isEmpty {
                        Button("Restore ^[\(missing.count) podcast](inflect: true)") {
                            isRestoring = true
                            Task {
                                await library.restore(missing)
                                isRestoring = false
                            }
                        }
                        .disabled(isRestoring)
                    }
                    if !backup.shows.isEmpty {
                        Button("Delete the backup", role: .destructive) { confirmsDeletion = true }
                            .confirmationDialog("Delete the backup in iCloud?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { backup.deleteAll() }
                            }
                    }
                } header: {
                    Text("iCloud")
                } footer: {
                    Text("Keeps the podcasts you follow, what you have played, saved and queued, and your settings in your own iCloud. Audio, transcripts and summaries stay on this iPhone.")
                }
                .listRowBackground(Theme.bubble)
                Section {
                    NavigationLink("Benchmark") { BenchmarkView() }
                } header: {
                    Text("Debug")
                } footer: {
                    Text("Measures how many episodes this iPhone should work on at once.")
                }
                .listRowBackground(Theme.bubble)
            }
            .onAppear {
                backup.read()
                size = AudioFiles.size
                export = library.exportFile()
            }
            .onChange(of: backup.isOn) { backup.read() }
            .onChange(of: library.cleanup) { size = AudioFiles.size }
            .page()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
