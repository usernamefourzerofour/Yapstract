import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var connection = Connection.shared
    @State private var library = Library.shared
    @State private var power = Power.shared
    @State private var sizeRevision = 0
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
                    Toggle("Download only when charging", isOn: $power.downloadsOnlyWhenCharging)
                    Toggle("Summarise only when charging", isOn: $power.onlyWhenCharging)
                    Toggle("Pause in Low Power Mode", isOn: $power.pausesInLowPowerMode)
                } header: {
                    Text("Battery")
                } footer: {
                    Text("This is for new episodes; one you start yourself runs right away. Transcribing and summarising happen on this iPhone and use the most battery. While charging, up to three episodes are worked on at once.")
                }
                .listRowBackground(Theme.bubble)
                Section {
                    Toggle("Save new episodes of favourites", isOn: $library.savesFavourites)
                } header: {
                    Text("Saved")
                } footer: {
                    Text("Favourites are the podcasts with a star. Their new episodes go on the Saved list, and leave it when you have played them.")
                }
                .listRowBackground(Theme.bubble)
                Section {
                    Picker("Use", selection: $library.timestamps) {
                        ForEach(Library.Timestamps.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                } header: {
                    Text("Chapters")
                } footer: {
                    Text("For episodes where the podcast has its own chapters. Other episodes always have Yapstract's, which are the key points of the summary.")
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
                                sizeRevision += 1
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
                    NavigationLink("Background work") { BackgroundLogView() }
                    NavigationLink("Benchmark") { BenchmarkView() }
                } header: {
                    Text("Debug")
                } footer: {
                    Text("Background work shows when iOS has let Yapstract work by itself. The benchmark measures how many episodes this iPhone should work on at once.")
                }
                .listRowBackground(Theme.bubble)
            }
            .onAppear {
                backup.read()
                export = library.exportFile()
            }
            .onChange(of: backup.isOn) { backup.read() }
            .onChange(of: library.cleanup) { sizeRevision += 1 }
            .task(id: sizeRevision) {
                let bytes = await Task.detached(priority: .utility) { AudioFiles.size }.value
                if !Task.isCancelled { size = bytes }
            }
            .page()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
