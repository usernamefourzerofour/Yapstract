import AppIntents

/// Lets a shortcut hand over the subscriptions it reads from Apple Podcasts.
struct ImportPodcastsIntent: AppIntent {
    static let title: LocalizedStringResource = "Import Podcasts"
    // Apple rejects builds whose intent texts contain the word "Apple" (error 90626).
    static let description = IntentDescription("Adds podcasts from feed addresses, podcast links or OPML text.")

    @Parameter(title: "Links or OPML", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = try await Library.shared.importSubscriptions(from: text, isSync: true)
        return .result(dialog: "\(result.message)")
    }
}
