import Foundation

/// Decides which episodes to work on at the same time.
///
/// Measured on an iPhone 15 Pro: two transcriptions at once each run at full speed, and iOS refuses a third.
/// Summaries do not get faster together, but one can be written while others are transcribed.
public enum WorkPlan {
    public enum Step: Equatable, Sendable { case transcribe, summarize }

    public struct Job: Equatable, Sendable {
        public var id: String
        public var step: Step
        /// Not started by the user.
        public var isAutomatic: Bool

        public init(id: String, step: Step, isAutomatic: Bool) {
            self.id = id
            self.step = step
            self.isAutomatic = isAutomatic
        }
    }

    public struct Limits: Equatable, Sendable {
        public var transcribing: Int
        public var summarizing = 1
        public var total: Int

        public init(transcribing: Int, total: Int) {
            self.transcribing = transcribing
            self.total = total
        }

        public static let one = Limits(transcribing: 1, total: 1)
        /// For when the phone has power and is not hot.
        public static let several = Limits(transcribing: 2, total: 3)
    }

    /// The jobs to start now, and the automatic one to stop when it is in the way of one the user has started.
    /// `waiting` is in the order of the feed.
    public static func next(waiting: [Job], running: [Job], limits: Limits) -> (start: [Job], stop: Job?) {
        // The user's own first. Then those that only lack a summary, so episodes get done one by one.
        let order = { (job: Job) in (job.isAutomatic ? 2 : 0) + (job.step == .transcribe ? 1 : 0) }
        let sorted = waiting.enumerated().sorted { (order($0.element), $0.offset) < (order($1.element), $1.offset) }.map(\.element)
        var active = running
        var start: [Job] = []
        var stop: Job?
        for job in sorted {
            let same = active.filter { $0.step == job.step }
            let isStepFull = same.count >= (job.step == .transcribe ? limits.transcribing : limits.summarizing)
            if !isStepFull, active.count < limits.total {
                active.append(job)
                start.append(job)
            } else if !job.isAutomatic, stop == nil {
                stop = running.last { $0.isAutomatic && (!isStepFull || $0.step == job.step) }
            }
        }
        return (start, stop)
    }
}
