/// Median and 95th percentile of one metric's samples, in milliseconds.
struct Summary: Codable, Equatable {
    var runs: Int
    var median: Double
    var p95: Double

    /// Nearest-rank percentiles. The median of an even count is the mean of the middle two.
    init(_ samples: [Double]) {
        let sorted = samples.sorted()
        runs = sorted.count
        guard !sorted.isEmpty else {
            median = .nan
            p95 = .nan
            return
        }
        let mid = sorted.count / 2
        median = sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
        let rank = Int((0.95 * Double(sorted.count)).rounded(.up))
        p95 = sorted[max(rank, 1) - 1]
    }
}
