# Working on Yapstract

Yapstract is a podcast player for iPhone and Apple Watch that transcribes and summarises episodes on the device (Swift, SwiftUI, SwiftData). See `README.md` for how it works and the project layout.

## Working with Erik

- Talk to Erik in Danish unless he writes in English. Code, comments, commit messages and the README stay in English.
- Keep answers short and clear.
- Ask before starting a NoMac Mac or phone: say what it is for and roughly what it costs. Always stop it afterwards.
- Ask before sending anything to TestFlight or App Store Connect.
- Never put keys or passwords in the code or the repo.

## Decisions

- iPhone and Apple Watch only, iOS 26.1 and watchOS 26. Must be publishable on the App Store.
- No account, no server. Transcription and summaries run on the phone.
- The iCloud backup (`CloudBackup`) is on by default and can be turned off. It holds the subscriptions, what was played, hidden, saved and queued, and the settings; not audio, transcripts or summaries. Not tested with a real iCloud account.
- Summaries are in the podcast's own language, or in English when the model lacks it: a very short text for the lists (`overview`), a long one for the episode's page and the watch (`details`, one paragraph for each quarter of an hour, see `SummaryLength`), and 3–5 key points. Summaries from before build 16 only have the short one.
- Favourites rank higher in the feed.
- The transcript on an episode's page is searched in a text field of its own, right under its heading, and the results show below it. Erik chose this over the system's search field at the top. The feed's search does not look in transcripts, also his choice.
- An episode has one list of chapters (`ChapterList`), under the summary and in the player: the podcast's own, or else the key points. When an episode has both, `Library.timestamps` decides, the podcast's by default; the two are never mixed.
- Look: "Snakketøjet", yellow and black with summaries as speech bubbles, the Gabarito font, and a talking mouth as the icon. Colours and fonts are in `App/Views/Theme.swift`, and for the watch in `Watch/WatchTheme.swift`. The app is light or dark as the iPhone is, and the watch, which has no such setting, as the iPhone app was when last open (`WatchState.isLight`); the icon's source is `design/icon.svg`, and `design/icon-dark.svg` for the iPhone's dark icons (the watch has none, also shown in the Dynamic Island). There the mouth itself must be yellow, never black with an outline, which looks like a caricature of a face.
- Speech engine: Apple `SpeechTranscriber`, behind the `Transcriber` protocol so WhisperKit can replace it.

## Status

- `Core/` is tested on Linux with Swift 6.2.
- The app builds without warnings with Xcode 27.2. Feeds, import, favourites and playback are tested in the Simulator. Transcription starts on a phone; its result, summaries and background work are not tested there yet.
- The watch app's look, saved episodes, mini player and player page are tested in the watch Simulator with a made-up feed. The watch plays on its own; it no longer controls the iPhone.
- On the watch's player page, dragging on the timeline is tested in the Simulator. The Digital Crown for the volume is not: the volume does not change in the Simulator. Only `WKInterfaceVolumeControl` can set the volume, so it lies unseen on the page, and a green bar next to the crown follows `AVAudioSession.outputVolume` while it changes. Not tried on a real watch.
- The watch's player has the podcast's picture as a darkened background, also in the light look, and the current chapter in a bubble that points at the timeline. `ViewThatFits` shortens the texts on small watches. Without chapters the buttons are larger, and the chapter button opens a page that can ask the iPhone for the summary, which brings chapters. The only other buttons are the queue and the chapters: the show notes are on the episode's page only. Seen in the watch Simulator, 46 and 40 mm.
- The watch looks for new episodes itself when the iPhone is away (`WatchFeeds`): when the feed is pulled down, and at most once an hour when the app opens. The iPhone sends it the feed addresses with the date of each podcast's newest episode (`PodcastFeed`), and only later episodes are new. Summaries are always made on the iPhone. What the watch does with an episode the iPhone lacks waits there until the next check (`WatchBridge.performEarly`). Finding an episode and its chapters is tested in the watch Simulator, but nothing between a real watch and iPhone.
- Show notes and chapters on the watch are not in `WatchState`, as it may only be about 64 KB. The watch asks for them with the message `extrasOf` and keeps the answer (`EpisodeExtras`). Pulling down the feed sends `refresh`. Not tried between a real watch and iPhone. A list on the watch does not report its scroll phases, so the distance alone starts the refresh.
- On the watch, the podcast's name and artwork on an episode's page, below the title and the date, open the podcast's page. While the episode is in the player, its page has a button that opens the player instead of the mini player. It asks the iPhone for the latest 20 episodes and has the ones the watch knows until then, with a spinner below them. The star there makes the podcast a favourite on the iPhone (`WatchCommand.favourite`). Both are seen in the watch Simulator with made-up answers, not tried with a real iPhone.
- An episode without a summary has a button on the watch that asks the iPhone for one (`WatchCommand.summarize`), whatever the power settings say. iOS gives an app woken by the watch about half a minute, which `Processor.start(isAwake:)` uses; the rest waits for a background task or for the app to be opened. Only the button is tested, in the watch Simulator.
- The watch's pages have no bar at the top: the clock, always white, has a dark corner of its own (`ClockCorner`), which must not move when the pages change, and the feed's three buttons are next to it. Erik chose this. Seen in the watch Simulator, 46 and 40 mm.
- Playback on the watch is tested in the watch Simulator (streaming, speaker route, skip, pause). Not tested: a real watch, headphones, wrist down, and messages between watch and iPhone (the paired Simulators did not connect).
- The queue and downloads on the watch are tested in the watch Simulator (download, playback without a connection, next in queue). Not tested: a real watch, and the queue passing between watch and iPhone. On the watch, changes to the queue show at once (`WatchState.apply`) and reach the iPhone with `transferUserInfo`.
- Transcribing a 3 hour 22 minute episode has worked on a phone. The model refused parts of its summary; iOS 27 reports that with `LanguageModelError`, not `GenerationError` (`ModelError` handles both). `Summarizer` then asks for plain text, where the permissive guardrails apply; not tested on a phone yet.
- Work is saved bit by bit (`PartialTranscript`, `PartialNotes`) and goes on after an interruption. Not tested on a phone: going on in the middle of a file (`AudioSlices`), background work, and the charging and Low Power Mode rules (`Power`). `WorkPlan` decides what runs at once: two transcriptions and one summary while charging and not hot, else one step at a time. Measured (with a benchmark page that has since been removed) on an iPhone 15 Pro, in English and on battery: 1 transcription 50× real time, 2 at once 108×, a third is refused ("Maximum number of recognizers reached"); summaries 16 parts a minute however many at once; one of each 1.47× as fast as in turn. Danish (the dictation engine) and all three together are not measured.
- Background work (`Processor`, from build 24): a short refresh task, a long task that needs the charger and is always asked for, and one on battery when the settings allow the waiting work. The long ones look for new episodes themselves. In the background work only runs while iOS keeps the app awake, and is stopped and saved before the app sleeps. Failed automatic work is tried up to five more times (`BackgroundPlan`). Settings > Debug > Background work shows what iOS has let the app do; not tested on a phone yet.
- Automatic downloads and summaries each have a setting for running only while charging, and one setting makes both pause in Low Power Mode (`Power`): `Downloader.resume` suspends and resumes them. iOS downloads outside the app, so ones already running go on when the phone is unplugged while the app sleeps.
- New episodes of favourites are saved automatically (`Library.savesFavourites`, on by default). A saved episode leaves the list when it has been played.
- Some podcasts (Kampagnesporet) publish a short teaser and later swap it for the real episode, with a new guid and the same date. `StandIn` finds these; the real episode takes over the bookmark and the place in the queue, and the teaser is hidden. The watch alone does not find the real one, as it only looks for later dates; the iPhone does.
- `SpeechTranscriber` does not support Danish on Erik's iPhone. `AppleTranscriber` then tries `DictationTranscriber`; it has transcribed a whole Danish episode on the phone, well enough for a sensible summary, but it misspells names.
- A refresh skips feeds that are the same as last time (`FeedMark`: the server's ETag and date, else a hash of the episodes), until the app has a new build number. It writes to the podcasts once, at the end: each change to the context makes every `@Query` fetch again.
- An import keeps feeds that are not added yet in `Library.pending` and tries them again at every refresh. `ImportPodcastsIntent` counts as a synchronisation and skips shows the user has unsubscribed from.
- Importing the Apple Podcasts library works on a phone with the shared shortcut that `AddPodcastsView` links to. The link stops working if the shortcut is no longer shared from iCloud.
- `SpeechTranscriber` is reported not to work in the Simulator. Test transcription on a phone.

## Commits

Commit messages in English, imperative mood.
