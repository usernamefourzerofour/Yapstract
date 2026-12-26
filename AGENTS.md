# Working on Yapstract

Yapstract is a podcast player for iPhone and Apple Watch that transcribes and summarises episodes on the device (Swift, SwiftUI, SwiftData). See `README.md` for how it works and the project layout.

## Working with Erik

- Talk to Erik in Danish unless he writes in English. Code, comments, commit messages and the README stay in English.
- Keep answers short and clear.
- Ask before starting a NoMac Mac or phone: say what it is for and roughly what it costs. Always stop it afterwards.
- Ask before sending anything to TestFlight or App Store Connect.
- Never put keys or passwords in the code or the repo.

## Decisions

- iPhone and Apple Watch only, iOS 26 and watchOS 26. Must be publishable on the App Store.
- No account, no server. Transcription and summaries run on the phone.
- Summaries are always in English: a short overview and 3–5 key points.
- Favourites rank higher in the feed.
- Speech engine: Apple `SpeechTranscriber`, behind the `Transcriber` protocol so WhisperKit can replace it.

## Status

- `Core/` is tested on Linux with Swift 6.2.
- `App/` and `Watch/` have only been checked for syntax. They have not been compiled against Apple's SDKs or run yet.
- Not verified: whether `SpeechTranscriber` supports Danish, and whether a shortcut can read feed URLs from the Apple Podcasts library (the help text in `AddPodcastsView` assumes it).
- `SpeechTranscriber` is reported not to work in the Simulator. Test transcription on a phone.

## Commits

Commit messages in English, imperative mood.
