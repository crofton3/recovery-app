import Foundation

/// One finished run. The id is made on the phone so a retried save never creates a duplicate.
struct RunRecord: Codable, Identifiable, Equatable {
    /// Where the distance came from. Missing means GPS (rows saved before treadmill runs existed).
    enum Source: String, Codable { case gps, treadmill }

    var id: String
    var date: String
    var startedAt: String
    /// Active time, pauses left out.
    var durationS: Int
    var distanceM: Double
    var runM: Double
    var walkM: Double
    var runS: Int
    var planRunM: Double?
    var planWalkM: Double?
    var planRounds: Int?
    var roundsDone: Int
    /// Achilles pain during the run, 0 to 10.
    var pain: Int?
    var notes: String?
    var segments: [RunSegment]?
    /// [[latitude, longitude]]. Left out of list queries and fetched when a run is opened.
    var route: [[Double]]?
    var source: Source?

    var isTreadmill: Bool { source == .treadmill }

    var started: Date? { ISO8601DateFormatter().date(from: startedAt) }

    /// Builds the record from what the tracker measured.
    static func make(plan: RunPlan, segments: [RunSegment], route: [[Double]], startedAt: Date, elapsed: TimeInterval) -> RunRecord {
        let runs = segments.filter { $0.kind == .run }
        let runM = runs.reduce(0) { $0 + $1.meters }
        let total = segments.reduce(0) { $0 + $1.meters }
        // Planned run intervals covered in full, including one a distance cap made shorter.
        let fullRuns = zip(plan.intervals, segments).filter { $0.kind == .run && $1.meters >= $0.meters - 0.5 }.count
        return RunRecord(
            id: UUID().uuidString.lowercased(), date: Day.string(startedAt), startedAt: ISO8601DateFormatter().string(from: startedAt),
            durationS: Int(elapsed.rounded()), distanceM: total, runM: runM, walkM: total - runM,
            runS: Int(runs.reduce(0) { $0 + $1.seconds }.rounded()),
            planRunM: plan.runMeters, planWalkM: plan.walkMeters, planRounds: plan.roundCount,
            roundsDone: fullRuns, pain: nil, notes: nil,
            segments: segments, route: thin(route), source: .gps)
    }

    /// A run typed in from the treadmill's display. Walking is optional; the rest counts as running.
    static func treadmill(finishedAt: Date, distanceM: Double, durationS: Int, walkM: Double = 0, walkS: Int = 0,
                          pain: Int? = nil, notes: String? = nil) -> RunRecord {
        let walkM = min(max(walkM, 0), distanceM)
        let walkS = min(max(walkS, 0), durationS)
        let startedAt = finishedAt.addingTimeInterval(-Double(durationS))
        return RunRecord(
            id: UUID().uuidString.lowercased(), date: Day.string(startedAt), startedAt: ISO8601DateFormatter().string(from: startedAt),
            durationS: durationS, distanceM: distanceM, runM: distanceM - walkM, walkM: walkM, runS: durationS - walkS,
            planRunM: nil, planWalkM: nil, planRounds: nil, roundsDone: 0, pain: pain, notes: notes,
            segments: [], route: [], source: .treadmill)
    }

    /// Keeps a route to at most `limit` points, always including the last one.
    static func thin(_ route: [[Double]], limit: Int = 400) -> [[Double]] {
        guard route.count > limit, limit > 1 else { return route }
        let step = Double(route.count - 1) / Double(limit - 1)
        return (0..<limit).map { route[Int((Double($0) * step).rounded())] }
    }
}
