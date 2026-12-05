import Foundation
import Observation

struct Checkin: Codable, Identifiable {
    var id: String
    var date: String
    var bodyWeight: Double?
    var waist: Double?
}

struct SessionDay: Codable {
    var date: String
}

@MainActor
@Observable
final class TrendsStore {
    var rangeDays = 30
    /// Every row in range from both sources, oldest first.
    var recovery: [RecoveryDaily] = []
    var health: [HealthDaily] = []
    var settings = UserSettings()
    /// Draws both sources on the same charts, to compare them while wearing both.
    var showBoth = false
    var trainingDays: Set<String> = []
    var checkins: [Checkin] = []
    var errorMessage: String?

    var source: RecoverySource { settings.recoverySource.flatMap(RecoverySource.init) ?? .whoop }
    /// One row per day under the Recovery source setting.
    var days: [RecoveryDaily] { RecoveryDaily.resolve(recovery, source: source) }
    var hasBothSources: Bool { Set(recovery.map(\.source)).count > 1 }
    /// What the score, sleep and load charts draw.
    var chartDays: [RecoveryDaily] { showBoth && hasBothSources ? recovery : days }
    /// The latest weight Apple Health has from elsewhere (a smart scale, say), if it is newer than the last check-in.
    var newerHealthWeight: (date: String, pounds: Double)? {
        guard let row = health.last(where: { $0.bodyMassLb != nil }), let pounds = row.bodyMassLb else { return nil }
        if let last = checkins.last(where: { $0.bodyWeight != nil })?.date, last >= row.date { return nil }
        return (row.date, pounds)
    }

    var from: Date { Calendar.current.date(byAdding: .day, value: -(rangeDays - 1), to: Date()) ?? Date() }

    func load() async {
        let start = Day.string(from)
        do {
            settings = try await API.get("user_settings", query: ["order": "created_at", "limit": "1"], as: UserSettings.self).first ?? UserSettings()
            recovery = try await API.get("recovery_daily", query: ["date": "gte.\(start)", "order": "date,source"])
            health = try await API.get("health_daily", query: ["date": "gte.\(start)", "order": "date"])
            let days: [SessionDay] = try await API.get("workout_sessions", query: ["date": "gte.\(start)", "completed_at": "not.is.null", "select": "date"])
            trainingDays = Set(days.map(\.date))
            checkins = try await API.get("checkins", query: ["order": "date", "limit": "60"])
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func setRange(_ days: Int) async {
        rangeDays = days
        await load()
    }

    static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
