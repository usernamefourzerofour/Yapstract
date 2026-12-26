import SwiftData
import SwiftUI

struct QueueView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(Library.queued) private var queue: [Episode]

    var body: some View {
        NavigationStack {
            List {
                ForEach(queue) { episode in
                    Button {
                        Player.shared.play(episode)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Artwork(url: episode.podcast?.artworkURL, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(episode.title).font(.yap(.headline, .bold)).foregroundStyle(Color.primary).lineLimit(2)
                                Text(episode.podcast?.title ?? "").font(.yap(.footnote)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .accessibilityHint("Plays the episode now")
                }
                .onMove { from, to in
                    var moved = queue
                    moved.move(fromOffsets: from, toOffset: to)
                    Library.shared.setQueue(moved)
                }
                .onDelete { offsets in
                    for index in offsets { queue[index].queuePosition = nil }
                    Library.shared.save()
                }
                .listRowBackground(Theme.bubble)
            }
            .page()
            // Shows the handles for moving and the buttons for removing.
            .environment(\.editMode, .constant(.active))
            .overlay {
                if queue.isEmpty {
                    ContentUnavailableView("Nothing in the queue", systemImage: "text.line.first.and.arrowtriangle.forward",
                                           description: Text("Swipe right on an episode and tap Queue."))
                }
            }
            .navigationTitle("Up next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
