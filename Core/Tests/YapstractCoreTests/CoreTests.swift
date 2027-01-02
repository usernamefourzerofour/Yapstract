import Foundation
import Testing
@testable import YapstractCore

private let sample = """
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:content="http://purl.org/rss/1.0/modules/content/">
<channel><title>Tech &amp; Te</title><itunes:author>Erik</itunes:author><language>da</language>
<image><url>https://e.com/small.jpg</url><title>Not the show title</title></image>
<itunes:image href="https://e.com/big.jpg"/>
<item><title><![CDATA[Første <b>afsnit</b>]]></title><guid>a1</guid><pubDate>Fri, 25 Dec 2026 06:00:00 +0100</pubDate>
<itunes:duration>1:02:03</itunes:duration><itunes:image href="https://e.com/episode.jpg"/>
<description>Kort</description><content:encoded><![CDATA[<p>Længere &amp; bedre</p><p>Tekst</p>]]></content:encoded>
<enclosure url="https://e.com/1.mp3?x=1&amp;y=2" type="audio/mpeg" length="1"/></item>
<item><title>No guid</title><pubDate>Thu, 24 Dec 2026 05:00:00 GMT</pubDate><enclosure url="https://e.com/2.mp3" type="audio/mpeg"/></item>
<item><title>Text only</title><guid>a3</guid></item>
</channel></rss>
"""

@Suite struct FeedParserTests {
    @Test func readsShowAndEpisodes() throws {
        let feed = try FeedParser.parse(Data(sample.utf8))
        #expect(feed.title == "Tech & Te")
        #expect(feed.author == "Erik")
        #expect(feed.language == "da")
        #expect(feed.artworkURL?.absoluteString == "https://e.com/big.jpg")
        #expect(feed.episodes.count == 2)
        let first = feed.episodes[0]
        #expect(first.title == "Første afsnit")
        #expect(first.duration == 3723)
        #expect(first.notes == "Længere & bedre\nTekst")
        #expect(first.audioURL?.absoluteString == "https://e.com/1.mp3?x=1&y=2")
        #expect(first.published == Date(timeIntervalSince1970: 1_798_174_800))
        #expect(feed.episodes[1].guid == "https://e.com/2.mp3")
        #expect(feed.episodes[1].published != nil)
    }

    @Test func rejectsWebPagesButKeepsBrokenFeeds() throws {
        #expect(throws: FeedError.notAFeed) { try FeedParser.parse(Data("<html><body>Hi</body></html>".utf8)) }
        let cut = sample.replacingOccurrences(of: "</channel></rss>", with: "<item><title>cut")
        #expect(try FeedParser.parse(Data(cut.utf8)).episodes.count == 2)
    }

    @Test func decodesEntities() {
        #expect(NoteText(html: "It&#8217;s &#x1F600; &ldquo;A&amp;B&rdquo; &#39;x&#039; &amp;#39;").text == "It’s 😀 “A&B” 'x' &#39;")
    }

    @Test func decodesNamedCharacters() {
        #expect(NoteText(html: "L&aelig;s p&aring; &Oslash;en, caf&eacute; &laquo;&euro;5&raquo; &frac12;").text == "Læs på Øen, café «€5» ½")
        #expect(NoteText(html: "&amp;oslash; &unknown; AT&T; a&nbsp;b &AMP").text == "&oslash; &unknown; AT&T; a b &AMP")
        #expect(HTMLEntities.characters.count == 253)
        let notes = NoteText(html: "<p>H&oslash;r</p> <p>Du finder den <a href=\"https://e.com/?a=1&amp;copy=2\">h&aelig;r</a></p>")
        #expect(notes.text == "Hør\nDu finder den hær")
        #expect(notes.links.first?.length == 3)
        #expect(notes.links.first?.url.absoluteString == "https://e.com/?a=1&copy=2")
    }

    @Test func keepsTextAfterAHeart() {
        #expect(NoteText(html: "<p>Thanks <3</p><p>See you</p>").text == "Thanks <3\nSee you")
    }

    @Test func keepsLinksInNotes() {
        let notes = NoteText(html: """
        <p>😀 See <a class="x" href="https://e.com/?a=1&amp;b=2"><b>the</b> shop</a> &amp; <a href='/local'>here</a></p>
        <p><a href="https://e.com/img"><img src="x"/></a><A HREF='mailto:hi@e.com'>Mail</A> <abbr title="href">x</abbr></p>
        """)
        #expect(notes.text == "😀 See the shop & here\n\nMail x")
        #expect(notes.links.map(\.url.absoluteString) == ["https://e.com/?a=1&b=2", "mailto:hi@e.com"])
        let scalars = Array(notes.text.unicodeScalars)
        let labels = notes.links.map { link in String(String.UnicodeScalarView(scalars[link.start..<link.start + link.length])) }
        #expect(labels == ["the shop", "Mail"])
    }

    @Test func durations() {
        #expect(FeedParser.duration("3723") == 3723)
        #expect(FeedParser.duration("62:03") == 3723)
        #expect(FeedParser.duration("") == nil)
        #expect(FeedParser.duration("abc") == nil)
    }
}

@Suite struct ImportTests {
    @Test func readsOPML() {
        let opml = """
        <?xml version="1.0"?><opml version="1.0"><body><outline text="All">
        <outline type="rss" text="A" xmlUrl="https://a.com/feed?x=1&amp;y=2"/><outline text="B" xmlurl="https://b.com/rss"/>
        <outline text="A again" xmlUrl="https://a.com/feed?x=1&amp;y=2"/></outline></body></opml>
        """
        #expect(SubscriptionImport(text: opml).feedURLs.map(\.absoluteString) == ["https://a.com/feed?x=1&y=2", "https://b.com/rss"])
    }

    @Test func readsPastedLinks() {
        let result = SubscriptionImport(text: """
        Hør den her https://podcasts.apple.com/dk/podcast/noget-godt/id1234567890?i=1000 og
        https://podcasts.apple.com/dk/podcast/id1234567890, feed://c.com/rss
        not-a-link
        """)
        #expect(result.appleIDs == ["1234567890"])
        #expect(result.feedURLs.map(\.absoluteString) == ["https://c.com/rss"])
        #expect(SubscriptionImport(text: "hello").isEmpty)
    }

    @Test func readsLookup() throws {
        let json = #"{"resultCount":2,"results":[{"collectionId":1,"feedUrl":"https://a.com/rss"},{"collectionId":2,"collectionName":"No feed"}]}"#
        let shows = try AppleLookup.shows(from: Data(json.utf8))
        #expect(shows.map(\.id) == ["1", "2"])
        #expect(shows.map(\.feedURL?.absoluteString) == ["https://a.com/rss", nil])
        #expect(AppleLookup.requestURL(ids: ["1", "2"], country: "DK").query() == "entity=podcast&id=1,2&country=DK")
    }
}

@Suite struct RankingTests {
    @Test func favouritesRankHigherButDoNotBuryNews() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let items: [(name: String, days: Double, favourite: Bool)] =
            [("new", 0, false), ("favourite", 2, true), ("old favourite", 10, true), ("older", 5, false)]
        let order = FeedRanking.sorted(items, published: { now.addingTimeInterval(-$0.days * 86_400) }, isFavorite: \.favourite)
        #expect(order.map(\.name) == ["favourite", "new", "older", "old favourite"])
    }
}

@Suite struct UnfinishedWorkTests {
    @Test func transcriptGoesOnWhereItStopped() throws {
        var partial = PartialTranscript(language: "en")
        partial.add(" One ", from: 0, to: 4)
        partial.add("", from: 4, to: 6)
        partial = try JSONDecoder().decode(PartialTranscript.self, from: JSONEncoder().encode(partial))
        #expect(partial.end == 6)
        partial.add("One", from: 0, to: 4)
        partial.add("Two", from: 6, to: 9)
        #expect(partial.segments == [.init(start: 0, text: "One"), .init(start: 6, text: "Two")])
    }

    @Test func refusedChunksCountAsRead() {
        var notes = PartialNotes(chunkSize: 100, language: "da")
        notes.add("A", start: 0, isPartial: false)
        notes.add("", start: 10, isPartial: true)
        notes.add("B", start: 20, isPartial: false)
        #expect(notes.chunksRead == 3 && notes.isPartial && notes.sections.map(\.start) == [0, 20])
    }
}

@Suite struct EpisodeMarkTests {
    @Test func roundTripIsShort() throws {
        let marks = [EpisodeMark(id: "0123456789ab", isPlayed: true),
                     EpisodeMark(id: "b", isHidden: true, isSaved: true, position: 125, queuePosition: 0)]
        let data = try JSONEncoder().encode(marks)
        #expect(try JSONDecoder().decode([EpisodeMark].self, from: data) == marks)
        #expect(try JSONEncoder().encode(marks[0]).count < 32)
    }

    @Test func savedAndStartedEpisodesGoFirst() {
        let marks = (0..<5).map { EpisodeMark(id: "\($0)", isPlayed: true) } + [EpisodeMark(id: "saved", isSaved: true), EpisodeMark(id: "queued", queuePosition: 0)]
        #expect(EpisodeMark.mostImportant(marks, limit: 4).map(\.id) == ["saved", "queued", "0", "1"])
    }
}

@Suite struct PointTimingTests {
    let transcript = Transcript(segments: [
        .init(start: 2, text: "næsten tre ud af ti biler har fejl på bremserne vi skal tale om test af anhænger bokse unge bilister og hyundai"),
        .init(start: 40, text: "ja er der noget opdatering siden sidst nu pakker vi hårdt mod julen"),
        .init(start: 100, text: "vi har lavet 7417 kontroller af bremser og dæk og næsten tre ud af ti biler har fejl"),
        .init(start: 160, text: "de unge bilister kører galt og en kvinde på 49 blev sigtet for spirituskørsel i Aarhus"),
        .init(start: 220, text: "så skal vi høre om en helt ny bil med software og ladning"),
        .init(start: 500, text: "en kvinde på 27 blev anholdt i Aarhus")])

    @Test func findsThePlaceInThePartAndNotTheOpening() {
        let points = ["7417 kontroller af bremser og dæk er udført, og tre ud af ti biler har fejl på bremserne.",
                      "En 49-årig kvinde blev sigtet for spirituskørsel i Aarhus.", "Noget helt andet."]
        let summary = EpisodeSummary(overview: "", keyPoints: points.map { KeyPoint(text: $0, start: 2) } + [KeyPoint(text: "Uden tid", start: nil)], isPartial: false)
        let timed = summary.timed(by: transcript, partStarts: [2, 500])
        #expect(timed.keyPoints.map(\.start) == [100, 160, 2, nil])
        #expect(timed.timed(by: transcript, partStarts: [2, 500]) == timed)
    }
}

@Suite struct WorkPlanTests {
    private func hear(_ id: String, automatic: Bool = true) -> WorkPlan.Job { .init(id: id, step: .transcribe, isAutomatic: automatic) }
    private func sum(_ id: String, automatic: Bool = true) -> WorkPlan.Job { .init(id: id, step: .summarize, isAutomatic: automatic) }

    @Test func fillsTheLimits() {
        let waiting = [hear("a"), hear("b"), hear("c"), sum("d"), sum("e")]
        #expect(WorkPlan.next(waiting: waiting, running: [], limits: .several).start == [sum("d"), hear("a"), hear("b")])
        #expect(WorkPlan.next(waiting: waiting, running: [], limits: .one).start == [sum("d")])
        #expect(WorkPlan.next(waiting: waiting, running: [hear("x"), hear("y")], limits: .several).start == [sum("d")])
        #expect(WorkPlan.next(waiting: [hear("a")], running: [hear("x"), hear("y")], limits: .several).start.isEmpty)
        // The charger was taken out.
        #expect(WorkPlan.next(waiting: waiting, running: [hear("x"), hear("y")], limits: .one).start.isEmpty)
    }

    @Test func automaticWorkGivesWayToTheUsers() {
        let own = hear("own", automatic: false)
        #expect(WorkPlan.next(waiting: [sum("d"), own], running: [], limits: .one).start == [own])
        #expect(WorkPlan.next(waiting: [own], running: [sum("d")], limits: .one).stop == sum("d"))
        #expect(WorkPlan.next(waiting: [own], running: [hear("x"), hear("y"), sum("z")], limits: .several).stop == hear("y"))
        #expect(WorkPlan.next(waiting: [own], running: [hear("x", automatic: false)], limits: .one).stop == nil)
        #expect(WorkPlan.next(waiting: [hear("a")], running: [hear("x")], limits: .one).stop == nil)
    }
}

@Suite struct ChapterListTests {
    let chapters = [Chapter(start: 0, title: "Intro"), Chapter(start: 190, title: "News")]
    let points = [KeyPoint(text: "No time", start: nil), KeyPoint(text: "Late", start: 400), KeyPoint(text: "Early", start: 65)]

    @Test func usesOneOfTheTwo() {
        #expect(ChapterList(chapters: chapters, points: points, prefersPodcast: true).entries.map(\.text) == ["Intro", "News"])
        let own = ChapterList(chapters: chapters, points: points, prefersPodcast: false)
        #expect(own.entries.map(\.text) == ["Early", "Late", "No time"])
        #expect(own.stops.map(\.start) == [65, 400])
    }

    @Test func usesTheOtherWhenOneIsMissing() {
        #expect(ChapterList(chapters: [], points: points, prefersPodcast: true).entries.count == 3)
        #expect(ChapterList(chapters: chapters, points: [], prefersPodcast: false).entries.count == 2)
    }
}

@Suite struct SummaryLengthTests {
    @Test func followsTheLengthOfTheEpisode() {
        #expect([0, 300, 1_800, 3_600, 7_200, 90_000].map { SummaryLength.paragraphs(for: $0) } == [1, 1, 2, 4, 8, 16])
    }

    @Test func sharesOutAllNotesInOrder() {
        let sections = (0..<10).map { TranscriptSegment(start: Double($0), text: "\($0)") }
        let groups = SummaryLength.groups(of: sections, paragraphs: 4)
        #expect(groups.map(\.count) == [2, 3, 2, 3] && groups.flatMap { $0 } == sections)
        #expect(SummaryLength.groups(of: Array(sections.prefix(2)), paragraphs: 4).count == 2)
    }

    @Test func paragraphIsOnlyTheText() {
        #expect(PlainSummary.paragraph("Here is the paragraph:\n\nTwo **hosts** talk.\nThey agree.") == "Two hosts talk. They agree.")
        #expect(PlainSummary.paragraph("## Summary\nOnly this: one line") == "Only this: one line")
        #expect(PlainSummary.paragraph("\n") == nil)
    }

    @Test func notesFromAnOlderVersionAreReadable() throws {
        let old = #"{"chunkSize":6000,"language":"da","chunksRead":1,"sections":[],"isPartial":false}"#
        #expect(try JSONDecoder().decode(PartialNotes.self, from: Data(old.utf8)).paragraphs == nil)
    }

    @Test func theWatchLosesLongTextsBeforeEpisodes() throws {
        let items = (0..<25).map {
            WatchState.Item(id: "\($0)", title: "T", podcast: "P", status: "", overview: "O", keyPoints: [], longText: String(repeating: "a", count: 4_000))
        }
        let read = try JSONDecoder().decode(WatchState.self, from: WatchState(items: items).encoded())
        #expect(read.items.count == 25 && read.items[0].longText != nil && read.items[24].longText == nil)
    }
}

@Suite struct PlainSummaryTests {
    @Test func readsOverviewAndPoints() {
        let result = PlainSummary.parse("Two hosts talk.\nThey disagree.\n\n1: First point.\n- [2] Second point.\n**Section 3:** Third")
        #expect(result.overview == "Two hosts talk. They disagree.")
        #expect(result.points.map(\.section) == [1, 2, 3])
        #expect(result.points.map(\.text) == ["First point.", "Second point.", "Third"])
        #expect(PlainSummary.parse("2026 was a big year.").overview == "2026 was a big year.")
    }

    @Test func summaryFromAnOlderVersionIsReadable() throws {
        let old = #"{"overview":"O","keyPoints":[],"isPartial":false}"#
        #expect(try JSONDecoder().decode(EpisodeSummary.self, from: Data(old.utf8)).language == nil)
    }

    @Test func recognisesRefusals() {
        #expect(PlainSummary.isRefusal("I’m sorry, but I can’t help with that."))
        #expect(PlainSummary.isRefusal(" \n"))
        #expect(PlainSummary.isRefusal("Beklager, det kan jeg ikke hjælpe med."))
        #expect(!PlainSummary.isRefusal("The hosts are sorry about the delay."))
    }
}

@Suite struct TranscriptTests {
    @Test func chunksKeepAllTextAndStartTimes() {
        let transcript = Transcript(segments: (0..<50).map { TranscriptSegment(start: Double($0), text: "word\($0) and more") })
        let chunks = transcript.chunks(maxCharacters: 100)
        #expect(chunks.allSatisfy { $0.text.count <= 100 })
        #expect(chunks.map(\.text).joined(separator: " ") == transcript.segments.map(\.text).joined(separator: " "))
        #expect(chunks[0].start == 0)
        #expect(chunks[1].text.hasPrefix("word\(Int(chunks[1].start)) "))
    }

    @Test func splitsOverlongSegments() {
        let text = (0..<40).map { "w\($0)" }.joined(separator: " ")
        let chunks = Transcript(segments: [TranscriptSegment(start: 5, text: text)]).chunks(maxCharacters: 30)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.text.count <= 30 && $0.start == 5 })
        #expect(chunks.map(\.text).joined(separator: " ") == text)
        #expect(Transcript.split(String(repeating: "x", count: 25), maxCharacters: 10).map(\.count) == [10, 10, 5])
    }

    @Test func searchIgnoresCaseAndAccents() {
        let transcript = Transcript(segments: [.init(start: 0, text: "En Café i byen"), .init(start: 1, text: "Noget andet")])
        #expect(transcript.matches("cafe") == [0])
        #expect(transcript.matches(" ") == [0, 1])
    }

    @Test func clock() {
        #expect(TimeText.clock(65) == "1:05")
        #expect(TimeText.clock(3723) == "1:02:03")
        #expect(TimeText.clock(.nan) == "0:00")
    }
}

@Suite struct ShortcutImportTests {
    @Test func exportCanBeImported() {
        let urls = ["https://a.com/rss?a=1&b=2", "https://b.com/feed"].map { URL(string: $0)! }
        let text = OPMLExport.text([("Q&A \"live\" <1>", urls[0]), ("Søndag", urls[1])])
        #expect(text.contains("Q&amp;A &quot;live&quot; &lt;1&gt;"))
        #expect(SubscriptionImport(text: text).feedURLs == urls)
    }

    /// The output of the "Apple Podcasts to Pocket Casts" shortcut: store links, else feeds, not escaped.
    @Test func readsOPMLBuiltByAShortcut() {
        let source = SubscriptionImport(text: """
        <?xml version="1.0" encoding="utf-8" standalone="no"?>
        <opml version="1.0">
        <body>
        <outline text="feeds">
        <outline xmlUrl="https://podcasts.apple.com/us/podcast/a/id1200361736?mt=2&uo=4" type="link" />
        <outline xmlUrl="https://example.com/feed?a=1&b=2" type="link" />
        <outline xmlUrl="https://example.com/other?a=1&amp;b=2" type="link" />
        </outline>
        </body>
        </opml>
        """)
        #expect(source.appleIDs == ["1200361736"])
        #expect(source.feedURLs.map(\.absoluteString) == ["https://example.com/feed?a=1&b=2", "https://example.com/other?a=1&b=2"])
    }
}

@Suite struct ChapterTests {
    @Test func readsFeedChapters() throws {
        let feed = try FeedParser.parse(Data("""
        <rss version="2.0" xmlns:psc="http://podlove.org/simple-chapters" xmlns:podcast="https://podcastindex.org/namespace/1.0">
        <channel><title>T</title><item><title>E</title><enclosure url="https://e.com/1.mp3" type="audio/mpeg"/>
        <podcast:chapters url="https://e.com/1.json" type="application/json+chapters"/>
        <psc:chapters version="1.2"><psc:chapter start="00:00:00" title="Intro"/><psc:chapter start="01:02:03.500" title="News"/></psc:chapters>
        </item></channel></rss>
        """.utf8))
        #expect(feed.episodes[0].title == "E")
        #expect(feed.episodes[0].chaptersURL?.absoluteString == "https://e.com/1.json")
        #expect(feed.episodes[0].chapters == [Chapter(start: 0, title: "Intro"), Chapter(start: 3723.5, title: "News")])
    }

    @Test func readsJSON() throws {
        let json = #"{"version":"1.2.0","chapters":[{"startTime":0,"title":"Intro"},{"startTime":9,"title":"Art","toc":false},{"startTime":30.5},{"startTime":60,"title":"News","img":"x"}]}"#
        #expect(try Chapter.fromJSON(Data(json.utf8)) == [Chapter(start: 0, title: "Intro"), Chapter(start: 60, title: "News")])
    }

    @Test func readsTimesInNotes() {
        let notes = """
        Buy our mug at 10:30 today!
        Timestamps:
        0:00 Intro
        (1:15) - Linux news
        • 1:02:03 – Q&A: 5 questions
        """
        #expect(Chapter.fromNotes(notes) == [Chapter(start: 0, title: "Intro"), Chapter(start: 75, title: "Linux news"),
                                             Chapter(start: 3723, title: "Q&A: 5 questions")])
        #expect(Chapter.fromNotes("12:00 Lunch\n08:00 Breakfast").isEmpty)
        #expect(Chapter.fromNotes("0:00 Only one").isEmpty)
    }
}

@Suite struct WatchTests {
    @Test func stateIsTrimmedToFit() throws {
        let item = { (n: Int) in
            WatchState.Item(id: "\(n)", title: "T", podcast: "P", status: "", overview: String(repeating: "a", count: 2_000), keyPoints: [])
        }
        let state = WatchState(items: (0..<50).map(item), nowPlaying: item(49), isPlaying: true)
        let data = try state.encoded()
        #expect(data.count <= 50_000)
        let read = try JSONDecoder().decode(WatchState.self, from: data)
        #expect(read.items.first?.id == "0")
        #expect(read.items.count > 15)
        #expect(read.nowPlaying?.id == "49")
    }

    @Test func stateFromAnOlderVersionIsReadable() throws {
        let old = #"{"items":[{"id":"1","title":"T","podcast":"P","status":"","keyPoints":[]}],"isPlaying":false}"#
        let state = try JSONDecoder().decode(WatchState.self, from: Data(old.utf8))
        #expect(state.items.first?.audioURL == nil && state.rate == nil)
    }

    @Test func podcastPageOnTheWatch() {
        let item = { (id: String, podcast: String, day: Double) in
            WatchState.Item(id: id, title: id, podcast: podcast, status: "", overview: nil, keyPoints: [], published: Date(timeIntervalSince1970: day))
        }
        var state = WatchState(items: [item("a", "P", 1), item("b", "Q", 2)], saved: [item("c", "P", 3), item("a", "P", 1)])
        #expect(state.episodes(of: "P").map(\.id) == ["c", "a"])
        // An episode that only the podcast's page has can be saved too.
        state.apply(.save(id: "d"), to: item("d", "P", 0))
        #expect(state.saved?.map(\.id) == ["d", "c", "a"])
    }

    @Test func countOfSavedFollowsChangesOnTheWatch() {
        let item = { (id: String) in WatchState.Item(id: id, title: id, podcast: "P", status: "", overview: nil, keyPoints: []) }
        var state = WatchState(items: [item("a")], saved: [item("b")], savedCount: 30)
        state.apply(.save(id: "a"))
        state.apply(.save(id: "a"))
        #expect(state.savedCount == 31)
        state.apply(.unsave(id: "b"))
        #expect(state.savedCount == 30)
    }

    @Test func aLongQueueDoesNotEmptyTheFeed() throws {
        let item = { (n: Int) in
            WatchState.Item(id: "\(n)", title: "T", podcast: "P", status: "", overview: String(repeating: "a", count: 2_000), keyPoints: [])
        }
        let state = WatchState(items: (0..<25).map(item), queue: (100..<130).map(item), saved: (200..<215).map(item))
        let data = try state.encoded()
        let read = try JSONDecoder().decode(WatchState.self, from: data)
        #expect(data.count <= 50_000 && read.items.count == 10 && read.queue?.first?.id == "100")
    }

    @Test func askingForASummaryKeepsTheEpisode() throws {
        let command = WatchCommand.summarize(id: "a")
        #expect(try JSONDecoder().decode(WatchCommand.self, from: JSONEncoder().encode(command)) == command && command.episode == "a")
        let item = WatchState.Item(id: "a", title: "a", podcast: "P", status: "", overview: nil, keyPoints: [], canSummarize: true)
        var state = WatchState(items: [item])
        state.apply(command)
        #expect(state == WatchState(items: [item]))
        #expect(try JSONDecoder().decode(WatchState.self, from: state.encoded()).items.first?.canSummarize == true)
    }

    @Test func savedChangesShowAtOnce() {
        let item = { (id: String) in WatchState.Item(id: id, title: id, podcast: "P", status: "", overview: nil, keyPoints: []) }
        var state = WatchState(items: ["a", "b"].map(item))
        state.apply(.save(id: "a"))
        state.apply(.save(id: "b"))
        state.apply(.save(id: "a"))
        #expect(state.saved?.map(\.id) == ["b", "a"])
        state.apply(.unsave(id: "b"))
        state.apply(.finished(id: "a"))
        #expect(state.saved?.isEmpty == true)
    }

    @Test func queueChangesShowAtOnce() {
        let item = { (id: String) in WatchState.Item(id: id, title: id, podcast: "P", status: "", overview: nil, keyPoints: []) }
        var state = WatchState(items: ["a", "b", "c"].map(item))
        state.apply(.queue(id: "b"))
        state.apply(.queue(id: "a"))
        state.apply(.queue(id: "b"))
        state.apply(.queue(id: "unknown"))
        #expect(state.queue?.map(\.id) == ["b", "a"])
        state.apply(.unqueue(id: "b"))
        state.apply(.finished(id: "a"))
        #expect(state.queue?.isEmpty == true && state.items.map(\.id) == ["b", "c"])
    }

    @Test func commandsRoundTrip() throws {
        for command in [WatchCommand.pause, .save(id: "a"), .unsave(id: "a"),
                        .progress(id: "a", position: 7), .finished(id: "a"), .queue(id: "a"), .unqueue(id: "a")] {
            #expect(try JSONDecoder().decode(WatchCommand.self, from: JSONEncoder().encode(command)) == command)
        }
    }
}

@Suite struct SummaryMarksTests {
    @Test(arguments: [
        ("Episode Summary**: The episode discusses \"*You Can See Everything*\" and more.", "The episode discusses \"You Can See Everything\" and more."),
        ("**Resumé:** Værten taler om *Naked Airport*.", "Værten taler om Naked Airport."),
        ("Summary: Two hosts talk.", "Two hosts talk."),
        ("Apple: a history of the company.", "Apple: a history of the company."),
        ("A **bold** claim, and 2 * 3 * 4 is 24.", "A bold claim, and 2 * 3 * 4 is 24."),
        ("Nothing to change here.", "Nothing to change here."),
        ("Summary:", "Summary:"),
    ]) func takesOutLabelsAndAsterisks(text: String, expected: String) {
        #expect(PlainSummary.withoutMarks(text) == expected)
    }

    @Test func storedSummariesAreCleaned() throws {
        let old = EpisodeSummary(overview: "Episode Summary**: Two hosts talk.", details: "About *Dune*.\n\nMore.", keyPoints: [], isPartial: true, language: "en")
        let read = try JSONDecoder().decode(EpisodeSummary.self, from: JSONEncoder().encode(old))
        #expect(read == EpisodeSummary(overview: "Two hosts talk.", details: "About Dune.\n\nMore.", keyPoints: [], isPartial: true, language: "en"))
    }
}

@Suite struct BackgroundPlanTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func waitsLongerAfterEachFailureAndThenGivesUp() {
        #expect(BackgroundPlan.retry(after: 1, from: now) == now.addingTimeInterval(1800))
        #expect(BackgroundPlan.retry(after: 5, from: now) == now.addingTimeInterval(9000))
        #expect(BackgroundPlan.retry(after: 6, from: now) == nil)
    }

    @Test func checksTheOnesLeftOutLastTimeFirst() {
        let checked = ["a": now, "b": now.addingTimeInterval(-60), "d": now]
        #expect(BackgroundPlan.checkOrder(["a", "b", "c", "d"]) { checked[$0] } == ["c", "b", "a", "d"])
    }
}

@Test func watchTrimmingKeepsTheSamePriorityAtEveryBoundary() throws {
    let rows = (0..<18).map { index in
        WatchState.Item(id: String(index), title: "Øresund", podcast: "News", status: "",
                        overview: nil, keyPoints: [], longText: index.isMultiple(of: 3) ? nil : "A longer text \(index)")
    }
    let full = WatchState(items: Array(rows.prefix(12)), nowPlaying: rows.last,
                          queue: Array(rows[12..<15]), saved: Array(rows.suffix(3)))
    var expected = full
    let encoder = JSONEncoder()
    for _ in 0...30 {
        let limit = try encoder.encode(expected).count
        let actual = try JSONDecoder().decode(WatchState.self, from: full.encoded(maxBytes: limit))
        #expect(actual == expected)
        if let i = expected.items.lastIndex(where: { $0.longText != nil }) { expected.items[i].longText = nil }
        else if let i = expected.saved?.lastIndex(where: { $0.longText != nil }) { expected.saved?[i].longText = nil }
        else if let i = expected.queue?.lastIndex(where: { $0.longText != nil }) { expected.queue?[i].longText = nil }
        else if expected.items.count > 10 { expected.items.removeLast() }
        else if expected.saved?.isEmpty == false { expected.saved?.removeLast() }
        else if expected.queue?.isEmpty == false { expected.queue?.removeLast() }
        else if !expected.items.isEmpty { expected.items.removeLast() }
    }
    let tiny = try JSONDecoder().decode(WatchState.self, from: full.encoded(maxBytes: 1))
    #expect(tiny == expected)
}

@Test func chunkLongUnicodeWordsAndExactBoundaries() {
    let word = String(repeating: "👩‍🔬", count: 1001)
    let pieces = Transcript.split(word, maxCharacters: 100)
    #expect(pieces.count == 11)
    #expect(pieces.joined() == word)
    let text = Transcript(segments: [.init(start: 0, text: "åb"), .init(start: 1, text: "cd"), .init(start: 2, text: "ef")])
    #expect(text.chunks(maxCharacters: 5) == [.init(start: 0, text: "åb cd"), .init(start: 2, text: "ef")])
}

@Test func extrasFitInAMessageAndKeepTheChapters() throws {
    let list = ChapterList(chapters: [Chapter(start: 0, title: "Intro"), Chapter(start: 60, title: "News")], points: [], prefersPodcast: true)
    let short = EpisodeExtras(notes: "Notes", chapters: list)
    #expect(try JSONDecoder().decode(EpisodeExtras.self, from: short.encoded()) == short)
    let data = try EpisodeExtras(notes: String(repeating: "Øl og 👩‍🔬 ", count: 20_000), chapters: list).encoded()
    let read = try JSONDecoder().decode(EpisodeExtras.self, from: data)
    #expect(data.count <= 50_000 && read.chapters == short.chapters && read.notes.hasSuffix("…") && read.notes.count > 1_000)
    #expect(try EpisodeExtras(notes: "Long notes", chapters: list).encoded(maxBytes: 1).count < 60)
}

@Test func extrasGiveOneListOfChapters() {
    let points = [KeyPoint(text: "Point", start: 5), KeyPoint(text: "No time", start: nil)]
    let own = EpisodeExtras(notes: "", chapters: ChapterList(chapters: [Chapter(start: 0, title: "Own")], points: points, prefersPodcast: true))
    let made = EpisodeExtras(notes: "", chapters: ChapterList(chapters: [], points: points, prefersPodcast: true))
    #expect(EpisodeExtras.entries(own, points: points).map(\.text) == ["Own"])
    #expect(EpisodeExtras.entries(made, points: points).map(\.text) == ["Point", "No time"])
    #expect(EpisodeExtras.entries(made, points: []).map(\.text) == ["Point"])
    #expect(EpisodeExtras.entries(nil, points: points).map(\.text) == ["Point", "No time"])
    #expect(EpisodeExtras.entries(nil, points: []).isEmpty)
}

@Test func lengthsAreShort() {
    #expect(TimeText.length(3_900).filter(\.isNumber) == "15")
    #expect(TimeText.length(5).filter(\.isNumber) == "1")
}

private func feed(_ days: [Int]) -> Data {
    let items = days.map { "<item><title>Day \($0)</title><guid>\($0)</guid><pubDate>0\($0) Dec 2026 08:00:00 GMT</pubDate><enclosure url=\"https://a.dk/\($0).mp3\" type=\"audio/mpeg\"/></item>" }
    return Data("<rss><channel><title>Yap</title>\(items.joined())</channel></rss>".utf8)
}

private func day(_ day: Int) -> Date { try! Date("2026-12-0\(day)T08:00:00Z", strategy: .iso8601) }

@Test func aLimitedFeedHasTheNewest() throws {
    #expect(try FeedParser.parse(feed([5, 4, 3, 2, 1]), limit: 2).episodes.map(\.guid) == ["5", "4"])
    #expect(try FeedParser.parse(feed([1, 2, 3, 4, 5]), limit: 2).episodes.count == 5)
}

@Test func theWatchFindsWhatTheIPhoneLacks() throws {
    let url = URL(string: "https://a.dk/feed")!
    let parsed = try FeedParser.parse(feed([5, 4, 3]))
    let known = PodcastFeed(url: url, isFavorite: true, latest: day(3))
    let found = known.new(in: parsed).map(\.item)
    #expect(found.map(\.id) == ["https://a.dk/feed|5", "https://a.dk/feed|4"] && found[0].podcast == "Yap")
    #expect(PodcastFeed(url: url, isFavorite: false, latest: nil).new(in: parsed).map(\.item.title) == ["Day 5"])
    #expect(PodcastFeed(url: url, isFavorite: false, latest: day(5)).new(in: parsed).isEmpty)
    let later = PodcastFeed(url: url, isFavorite: true, latest: day(4))
    #expect(found.map { PodcastFeed.isNew($0, among: [later]) } == [true, false])
    #expect(!PodcastFeed.isNew(found[0], among: []))

    var phone = found[0]
    phone.overview = "Summary"
    var state = WatchState(items: [phone])
    state.add(found)
    #expect(state.items.map(\.id) == found.map(\.id) && state.items[0].overview == "Summary")
}

@Test func commandsKnowTheirEpisode() {
    #expect(WatchCommand.pause.episode == nil && WatchCommand.progress(id: "a", position: 3).episode == "a" && WatchCommand.save(id: "b").episode == "b")
}

@Test func tooManyFeedsAreCut() throws {
    let feeds = (0..<2_000).map { PodcastFeed(url: URL(string: "https://example.com/podcasts/\($0)/feed.xml")!, isFavorite: false, latest: .now) }
    let data = try PodcastFeed.encoded(feeds)
    let read = try JSONDecoder().decode([PodcastFeed].self, from: data)
    #expect(data.count <= 60_000 && read.count > 400 && read == Array(feeds.prefix(read.count)))
    #expect(try JSONDecoder().decode([PodcastFeed].self, from: PodcastFeed.encoded(Array(feeds.prefix(3)))).count == 3)
}

@Test func aFavouriteChosenOnTheWatchCoversThePodcast() throws {
    func item(_ id: String, _ podcast: String) -> WatchState.Item {
        .init(id: id, title: id, podcast: podcast, status: "", overview: nil, keyPoints: [], isFavorite: false)
    }
    var state = WatchState(items: [item("a", "One"), item("b", "Two")], nowPlaying: item("c", "One"), saved: [item("d", "One")])
    state.apply(.favourite(id: "a"))
    #expect(state.items.map(\.isFavorite) == [true, false])
    #expect(state.nowPlaying?.isFavorite == true)
    #expect(state.saved?.first?.isFavorite == true)
    #expect(state.queue == nil)
    // Asked from an episode that none of the lists has.
    state.apply(.unfavourite(id: "e"), to: item("e", "One"))
    #expect(state.items.map(\.isFavorite) == [false, false])
    let command = WatchCommand.unfavourite(id: "e")
    #expect(command.episode == "e")
    #expect(try JSONDecoder().decode(WatchCommand.self, from: JSONEncoder().encode(command)) == command)
}

@Suite struct TranscriptSearchTests {
    private let transcript = Transcript(segments: [
        .init(start: 0, text: "Velkommen til Ålborg. Vi taler om machine"),
        .init(start: 5, text: "learning i dag."),
        .init(start: 9, text: "Machine learning er svært, og machine learning er sjovt 😀."),
        .init(start: 15, text: "Farvel fra ålborg"),
    ])

    @Test func findsWordsAcrossSegments() {
        #expect(transcript.matches("machine learning") == [0, 2])
        #expect(transcript.matches(" ÅLBORG ") == [0, 3])
        #expect(transcript.matches("farvel") == [3])
        #expect(transcript.matches("e") == [0, 1, 2, 3])
        #expect(transcript.matches("findes ikke").isEmpty)
        #expect(transcript.matches("") == [0, 1, 2, 3])
        #expect(Transcript(segments: []).matches("x").isEmpty)
    }
}

@Test func aTeaserIsReplacedByTheRealEpisode() {
    func day(_ day: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(day) * 86_400) }
    func item(_ guid: String, _ published: Date, _ duration: TimeInterval?) -> ParsedEpisode {
        var episode = ParsedEpisode()
        (episode.guid, episode.published, episode.duration) = (guid, published, duration)
        return episode
    }
    func replaced(_ guid: String, _ published: Date, _ duration: TimeInterval?, _ items: [ParsedEpisode]) -> [String: String] {
        var feed = ParsedFeed()
        feed.episodes = items
        return StandIn.replaced([.init(guid: guid, published: published, duration: duration), .init(guid: "old", published: day(1), duration: 2_900)], in: feed)
    }
    let old = item("old", day(1), 2_900), real = item("real", day(8), 2_754)
    #expect(replaced("teaser", day(8), 32, [real, old]) == ["teaser": "real"])
    // Both in the feed, such as a trailer next to its episode.
    #expect(replaced("teaser", day(8), 32, [real, item("teaser", day(8), 32), old]).isEmpty)
    // Another date, a new guid for the same episode, and an unknown length.
    #expect(replaced("teaser", day(7), 32, [real, old]).isEmpty)
    #expect(replaced("moved", day(8), 2_754, [real, old]).isEmpty)
    #expect(replaced("teaser", day(8), nil, [real, old]).isEmpty)
    // Left out because the feed only has the latest ones.
    #expect(replaced("short", day(8), 32, [item("new", day(9), 3_000), real]).isEmpty)
    #expect(replaced("teaser", day(8), 32, []).isEmpty)
}
