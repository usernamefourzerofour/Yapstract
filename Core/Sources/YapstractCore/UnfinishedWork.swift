import Foundation

/// The part of an episode that has been transcribed so far. iOS can stop the app at any time, so the work goes
/// on from here instead of from the start.
public struct PartialTranscript: Codable, Equatable, Sendable {
    public var language: String
    public private(set) var segments: [TranscriptSegment] = []
    /// Everything before this time is done.
    public private(set) var end: TimeInterval = 0

    public init(language: String) { self.language = language }

    /// Results from before `end` are left out, so nothing is heard twice.
    public mutating func add(_ text: String, from start: TimeInterval, to end: TimeInterval) {
        guard end > self.end else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { segments.append(TranscriptSegment(start: start, text: text)) }
        self.end = end
    }
}

/// The notes for a summary that has not been written yet.
public struct PartialNotes: Codable, Equatable, Sendable {
    /// The notes only fit a transcript that is split in the same way.
    public var chunkSize: Int
    /// The code of the language they are written in.
    public var language: String
    public var chunksRead = 0
    public var sections: [TranscriptSegment] = []
    /// True when the language model refused a chunk.
    public var isPartial = false
    /// The paragraphs of the long text written so far. Optional, so notes saved by an older version can still be read.
    public var paragraphs: [String]?

    public init(chunkSize: Int, language: String) {
        self.chunkSize = chunkSize
        self.language = language
    }

    public mutating func add(_ notes: String, start: TimeInterval, isPartial: Bool) {
        if !notes.isEmpty { sections.append(TranscriptSegment(start: start, text: notes)) }
        self.isPartial = self.isPartial || isPartial
        chunksRead += 1
    }
}
