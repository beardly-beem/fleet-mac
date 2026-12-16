import Foundation

enum Metric: String, Codable, CaseIterable {
    case newCardShows = "new_card_shows"
    case openCard = "open_card"
    case sendRoundTrip = "send_round_trip"
    case coldLoad = "cold_load"

    var label: String {
        switch self {
        case .newCardShows: "New card shows"
        case .openCard: "Open a card"
        case .sendRoundTrip: "Send round trip"
        case .coldLoad: "Cold load"
        }
    }
}

struct BenchResults: Codable {
    var target = "web board in WKWebView"
    var measuredAt = Date()
    var machine: String
    var macOS: String
    var pageVisibility: String
    var fakeSendDelayMs = 50
    var summary: [String: Summary]
    var samplesMs: [String: [Double]]

    init(samples: [Metric: [Double]], visibility: String, options: Options) {
        machine = Host.current().localizedName ?? "unknown"
        macOS = ProcessInfo.processInfo.operatingSystemVersionString
        pageVisibility = visibility
        samplesMs = Dictionary(uniqueKeysWithValues: samples.map { ($0.key.rawValue, $0.value.map { ($0 * 10).rounded() / 10 }) })
        summary = samplesMs.mapValues(Summary.init)
    }

    func table() -> String {
        var lines = ["Metric            Runs   Median ms     p95 ms"]
        for metric in Metric.allCases {
            guard let s = summary[metric.rawValue] else { continue }
            lines.append(metric.label.padding(toLength: 18, withPad: " ", startingAt: 0)
                + String(format: "%4d %11.1f %10.1f", s.runs, s.median, s.p95))
        }
        return lines.joined(separator: "\n")
    }

    func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        encoder.keyEncodingStrategy = .convertToSnakeCase
        try encoder.encode(self).write(to: url)
    }
}
