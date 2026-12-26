import AVFoundation
import Speech

/// Reads an audio file from a given time, in slices, in the format the speech engine wants.
/// Only used by one task at a time.
final class AudioSlices: @unchecked Sendable {
    private let file: AVAudioFile
    private let converter: AVAudioConverter
    private let format: AVAudioFormat
    private var isFirst = true
    private var sliceEnd: AVAudioFramePosition = 0

    init?(file: AVAudioFile, from start: TimeInterval, format: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return nil }
        self.file = file
        self.converter = converter
        self.format = format
        file.framePosition = min(AVAudioFramePosition(start * file.processingFormat.sampleRate), file.length)
    }

    var isAtEnd: Bool { file.framePosition >= file.length }

    /// The next stretch of audio. Read it to the end before asking for another.
    func next(seconds: TimeInterval) -> AsyncStream<AnalyzerInput> {
        sliceEnd = min(file.framePosition + AVAudioFramePosition(seconds * file.processingFormat.sampleRate), file.length)
        return AsyncStream(unfolding: { self.read() })
    }

    /// One second or less. Nil at the end of the slice.
    func read() -> AnalyzerInput? {
        while file.framePosition < sliceEnd {
            let source = file.processingFormat
            let count = AVAudioFrameCount(min(AVAudioFramePosition(source.sampleRate), sliceEnd - file.framePosition))
            let time = CMTime(value: file.framePosition, timescale: CMTimeScale(source.sampleRate))
            guard let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: count),
                  (try? file.read(into: input, frameCount: count)) != nil, input.frameLength > 0,
                  let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(count) * format.sampleRate / source.sampleRate) + 1024)
            else {
                // A damaged end of the file: what has been heard so far still counts.
                file.framePosition = file.length
                return nil
            }
            var isUsed = false
            converter.convert(to: output, error: nil) { _, status in
                status.pointee = isUsed ? .noDataNow : .haveData
                defer { isUsed = true }
                return isUsed ? nil : input
            }
            guard output.frameLength > 0 else { continue }
            // Without a time, a buffer follows directly after the one before it.
            defer { isFirst = false }
            return AnalyzerInput(buffer: output, bufferStartTime: isFirst ? time : nil)
        }
        return nil
    }
}
