import Foundation

/// The demo's Apple Health rows, and its stand-in for the `recovery_daily` view.
extension DemoBackend {
    /// Stands in for the `recovery_daily` view: one row per date per source, in shared terms.
    func recoveryRows() -> [[String: Any]] {
        func map(_ row: [String: Any], source: String, _ columns: [String: String]) -> [String: Any] {
            var out: [String: Any] = ["date": row["date"] ?? "", "source": source]
            for (from, to) in columns where row[from] != nil { out[to] = row[from] }
            return out
        }
        let whoop = (tables["whoop_daily"] ?? []).map {
            map($0, source: "whoop", ["recovery_score": "score", "strain": "load", "hrv": "hrv_rmssd", "rhr": "rhr",
                                      "sleep_hours": "sleep_hours", "sleep_performance": "sleep_performance"])
        }
        let health = (tables["health_daily"] ?? []).map { row in
            var out = map(row, source: "apple_health", ["readiness": "score", "load": "load", "hrv_sdnn": "hrv_sdnn", "rhr": "rhr",
                                                        "sleep_hours": "sleep_hours", "baseline_nights": "baseline_nights"])
            if let hours = (row["sleep_hours"] as? NSNumber)?.doubleValue {
                let need = (row["sleep_need_hours"] as? NSNumber)?.doubleValue ?? SleepScore.defaultNeed
                out["sleep_performance"] = SleepScore.performance(hours: hours, need: need)
            }
            return out
        }
        return whoop + health
    }

    private func rounded(_ value: Double, _ scale: Double) -> Double { (value * scale).rounded() / scale }

    /// Apple Health summaries for the same 30 days, with walking getting steadily more even.
    func seedHealth() {
        for ago in 0..<30 {
            let x = Double(ago)
            let ready = sin(x * 0.8 + 0.4)
            let effort = abs(sin(x * 0.7))
            var row: [String: Any] = ["date": day(ago), "baseline_nights": 30, "sleep_need_hours": 8, "workouts": [[String: Any]]()]
            let values: [String: Double] = [
                "readiness": max(25, (64 + 20 * ready).rounded()),
                "hrv_sdnn": (54 + 9 * ready).rounded(),
                "rhr": (52 + 3 * cos(x)).rounded(),
                "sleep_hours": rounded(7.0 + 0.8 * cos(x * 0.6), 100),
                "load": rounded(8.8 + 4.2 * effort, 10),
                "active_kcal": (520 + 180 * effort).rounded(),
                "exercise_min": (35 + 25 * effort).rounded(),
                "steps": (6200 + 1500 * sin(x * 0.9)).rounded(),
                "walking_asymmetry": rounded(3.5 + x * 0.35 + 0.8 * abs(sin(x * 1.3)), 100),
                "walking_speed": rounded(1.24 - x * 0.008 + 0.03 * sin(x), 1000),
            ]
            for (key, value) in values { row[key] = value }
            if ago == 3 { row["workouts"] = [["id": "demo-swim", "name": "Swim", "minutes": 32, "kcal": 240] as [String: Any]] }
            add("health_daily", [row])
        }
    }
}
