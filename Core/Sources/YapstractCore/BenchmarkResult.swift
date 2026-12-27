import Foundation

/// How fast a number of jobs went when they ran at the same time.
public struct BenchmarkResult: Equatable, Sendable {
    public var jobs: Int
    public var failed: Int
    public var seconds: TimeInterval

    public init(jobs: Int, failed: Int, seconds: TimeInterval) {
        self.jobs = jobs
        self.failed = failed
        self.seconds = seconds
    }

    /// Jobs done per second, all together.
    public var rate: Double { seconds > 0 ? Double(jobs - failed) / seconds : 0 }

    /// The number of jobs at once that gets the most done. More at once has to be clearly faster, by a tenth, to be
    /// worth the heat and the memory. Nil when nothing worked.
    public static func best(_ results: [BenchmarkResult]) -> BenchmarkResult? {
        var best: BenchmarkResult?
        for result in results.sorted(by: { $0.jobs < $1.jobs }) where result.failed == 0 && result.rate > 0 {
            if let current = best, result.rate < current.rate * 1.1 { continue }
            best = result
        }
        return best
    }
}
