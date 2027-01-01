# Yapstract

A podcast player for iPhone and Apple Watch that transcribes new episodes on the phone and writes a summary with 3–5 key points, longer for longer episodes, in the podcast's own language. No account and no server. Your subscriptions, what you have played and your settings are backed up to your own iCloud, unless you turn that off.

> **Status:** early development. The app builds and is being tested; it is not on the App Store yet.

## How it works

1. Subscribe with an RSS address, an Apple Podcasts link, an OPML file, or import all your Apple Podcasts shows with a ready-made shortcut.
2. New episodes are downloaded on Wi-Fi, or also on cellular data if you allow it in the settings: the latest one when you subscribe, then up to 3 per podcast on each refresh. The app looks for them when it is opened, and in the background when iOS allows it, mostly while the iPhone charges.
3. Apple's `SpeechTranscriber` turns the audio into text with timestamps. Languages it lacks, such as Danish, go to `DictationTranscriber` if the phone has them there.
4. Apple's on-device language model takes notes on each part and writes the summary from the notes. Key points link to the place in the episode.
5. The podcast's own chapters are shown, from the audio file, the feed (Podcasting 2.0 or Podlove) or a list of times in the show notes.
6. The search field in the feed also looks in the transcripts. A result shows what is said and when, and opens the places in the episode.
7. The feed is newest first, but favourites count as 3 days newer (`FeedRanking.favoriteBoost`).

Audio is deleted when an episode has been played, or by another rule chosen in the settings. The transcript and summary stay.

## Requirements

iOS 26.1 and watchOS 26. Summaries need Apple Intelligence (iPhone 15 Pro or newer). The Simulator has no speech transcription, so test that on a phone.

## Layout

| Path | Contents |
| --- | --- |
| `project.yml` | XcodeGen spec; the `.xcodeproj` and `Info.plist` files are generated from it. |
| `Core/` | Swift package without Apple UI frameworks: feed parsing, import, ranking, transcript handling, watch messages. Its tests also run on Linux. |
| `App/` | The iPhone app. `Services/` holds downloading, transcription, summaries, playback and the watch link. |
| `Watch/` | The watch app: feed, summaries, saved episodes, the queue, and playback on the watch itself (downloaded or streamed, through the speaker or headphones). |
| `Shared/` | Drawing used by both apps. |
| `WatchWidget/` | The complication for watch faces. |

## Build

```sh
xcodegen generate && open Yapstract.xcodeproj
swift test --package-path Core
```

The Xcode project is generated and not checked in. To run on a device, set your own development team and bundle identifiers in `project.yml`.

## Privacy

The developer collects no data. See the [privacy policy](PRIVACY.md).

## About this project

Yapstract is a hobby project, openly "vibe coded" with the help of AI (Claude by Anthropic) and maintained in spare time. Issues and pull requests are welcome, but responses may be slow.

## License

[MIT](LICENSE). The Gabarito font in `App/Fonts/` has its own licence, the [SIL Open Font License](App/Fonts/Gabarito-OFL.txt).
