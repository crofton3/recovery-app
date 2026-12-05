import Foundation
import Observation

@MainActor
@Observable
final class AppStore {
    var settings = UserSettings()
    var whoop: WhoopDaily?
    /// The latest Apple Health summary.
    var health: HealthDaily?
    /// Recent days from both sources, for picking what Today shows.
    private(set) var recentRecovery: [RecoveryDaily] = []
    var healthConnected = HealthSync.shared.connected
    var healthMessage: String?
    var logs: [DailyLog] = []
    var waterOz = 0
    var schedule: [ScheduleItem] = []
    var pain = 0
    var swelling = 0
    var achillesLogged = false
    var errorMessage: String?
    var loaded = false
    /// The day ("yyyy-MM-dd") of the last refresh where everything loaded. Nil until one has.
    private(set) var cleanDay: String?
    var whoopConnected: Bool?
    var whoopMessage: String?
    var syncing = false
    private let connector = WhoopConnector()
    private let healthSync: HealthSync

    init(healthSync: HealthSync = .shared) {
        self.healthSync = healthSync
        healthConnected = healthSync.connected
    }

    var recoverySource: RecoverySource { settings.recoverySource.flatMap(RecoverySource.init) ?? .whoop }
    var sleepNeedHours: Double { settings.sleepNeedHours ?? SleepScore.defaultNeed }
    var healthAvailable: Bool { healthSync.isAvailable }

    /// The newest day under the Recovery source setting.
    var today: RecoveryDaily? { RecoveryDaily.resolve(recentRecovery, source: recoverySource).last }

    /// Which source the Today card is showing, even before it has data.
    var shownSource: RecoveryDaily.Origin { today?.source ?? (recoverySource == .appleHealth ? .appleHealth : .whoop) }

    var calories: Int { FuelMath.totals(logs).calories }
    var protein: Int { FuelMath.totals(logs).protein }
    var calorieTarget: Int { settings.calorieTarget ?? 2550 }
    var proteinTarget: Int { settings.proteinTarget ?? 190 }
    var waterTarget: Int { settings.waterTargetOz ?? 110 }

    /// Manual strain targets, saved on this device by WHOOP day ("yyyy-MM-dd").
    private(set) var manualStrainMax: [String: Double] =
        (UserDefaults.standard.dictionary(forKey: "manualStrainMax") as? [String: Double]) ?? [:]

    private var strainDay: String { today?.date ?? Day.string() }

    /// The manual strain target for the WHOOP day on screen, if one is set. It is copied from WHOOP, so it only applies there.
    var strainMaxOverride: Double? { shownSource == .whoop ? manualStrainMax[strainDay] : nil }

    /// Today's optimal strain (or load) range. The top is the most to aim for today.
    var strainTarget: ClosedRange<Double>? {
        StrainTarget.range(recovery: today?.score, manualMax: strainMaxOverride)
    }

    /// Sets the strain target for the WHOOP day on screen. Nil goes back to the estimate.
    func setStrainMax(_ value: Double?) {
        if let value, value > 0 { manualStrainMax[strainDay] = min(value, 21) } else { manualStrainMax[strainDay] = nil }
        // Keep the last 30 days only.
        manualStrainMax = Dictionary(uniqueKeysWithValues: manualStrainMax.sorted { $0.key > $1.key }.prefix(30).map { ($0.key, $0.value) })
        UserDefaults.standard.set(manualStrainMax, forKey: "manualStrainMax")
    }

    /// Weeks since surgery, counting the first week as week 1. Nil until a surgery date is set.
    var weekPostOp: Int? {
        guard let s = settings.surgeryDate, let d = Day.parse(s) else { return nil }
        let days = Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0
        return max(days, 0) / 7 + 1
    }

    func refresh() async {
        let today = Day.string()
        var errors: [String] = []

        func attempt<T>(_ label: String, _ work: () async throws -> T) async -> T? {
            do { return try await work() } catch { errors.append("\(label): \(error.localizedDescription)"); return nil }
        }

        if let s: [UserSettings] = await attempt("settings", { try await API.get("user_settings", query: ["order": "created_at", "limit": "1"]) }) {
            settings = s.first ?? UserSettings()
        }
        let recentQuery = ["order": "date.desc", "limit": "14"]
        var whoopDays = recentRecovery.filter { $0.source == .whoop }
        var healthDays = recentRecovery.filter { $0.source == .appleHealth }
        if let w: [WhoopDaily] = await attempt("whoop", { try await API.get("whoop_daily", query: recentQuery) }) {
            whoop = w.first
            whoopDays = w.map { RecoveryDaily(whoop: $0) }
        }
        if let h: [HealthDaily] = await attempt("apple health", { try await API.get("health_daily", query: recentQuery) }) {
            health = h.first
            healthDays = h.map { RecoveryDaily(health: $0) }
        }
        recentRecovery = whoopDays + healthDays
        if let l: [DailyLog] = await attempt("food", { try await API.get("daily_logs", query: ["date": "eq.\(today)", "order": "created_at"]) }) {
            logs = l
        }
        if let st: [DailyStatus] = await attempt("water", { try await API.get("daily_status", query: ["date": "eq.\(today)"]) }) {
            waterOz = st.first?.waterOz ?? 0
        }
        if let sc: [ScheduleItem] = await attempt("schedule", { try await API.get("schedule_items", query: ["weekday": "eq.\(Day.weekday)", "order": "reminder_time"]) }) {
            schedule = sc
        }
        if let a: [AchillesDaily] = await attempt("achilles", { try await API.get("achilles_daily", query: ["date": "eq.\(today)"]) }) {
            if let first = a.first {
                pain = first.pain; swelling = first.swelling; achillesLogged = true
            } else if let cleanDay, cleanDay != today {
                pain = 0; swelling = 0; achillesLogged = false
            }
        }
        errorMessage = errors.first
        if errors.isEmpty { cleanDay = today }
        loaded = true
    }

    func saveAchilles() async {
        do {
            try await API.upsert("achilles_daily", AchillesDaily(date: Day.string(), pain: pain, swelling: swelling, notes: nil), onConflict: "date")
            achillesLogged = true
            errorMessage = nil
            Task { await NotificationPlanner.refresh() }
        } catch { errorMessage = error.localizedDescription }
    }

    func addWater(_ oz: Int) async {
        let previous = waterOz
        waterOz += oz  // optimistic
        do {
            try await API.upsert("daily_status", DailyStatus(date: Day.string(), waterOz: waterOz), onConflict: "date")
            errorMessage = nil
            HealthWriter.shared.syncWater(date: Day.string(), ounces: waterOz)
        } catch {
            waterOz = previous
            errorMessage = error.localizedDescription
        }
    }

    /// Saves a check-in made on an earlier day, leaving today's values alone.
    func saveCheckin(pain: Int, swelling: Int, on day: String) async -> Bool {
        do {
            try await API.upsert("achilles_daily", AchillesDaily(date: day, pain: pain, swelling: swelling, notes: nil), onConflict: "date")
            return true
        } catch { return false }
    }

    /// Adds water to an earlier day's total.
    func addWater(_ oz: Int, on day: String) async -> Bool {
        do {
            let rows: [DailyStatus] = try await API.get("daily_status", query: ["date": "eq.\(day)"])
            let total = (rows.first?.waterOz ?? 0) + oz
            try await API.upsert("daily_status", DailyStatus(date: day, waterOz: total), onConflict: "date")
            HealthWriter.shared.syncWater(date: day, ounces: total)
            return true
        } catch { return false }
    }

    // MARK: Sources

    /// Pulls from whichever sources are in use. `quiet` is for launch.
    func syncSources(whoopDays: Int, healthDays: Int, quiet: Bool = false) async {
        if recoverySource != .appleHealth { await syncWhoop(days: whoopDays, quiet: quiet) }
        await refreshHealth(days: healthDays, quiet: quiet)
    }

    // MARK: Apple Health

    func connectHealth() async {
        healthMessage = nil
        do {
            try await healthSync.connect()
            healthConnected = true
            healthSync.startObserving()
            // WHOOP still wins on any day it has a score, so switching to Auto changes nothing for a WHOOP wearer.
            if recoverySource == .whoop { await saveRecoverySettings(RecoverySettingsPatch(recoverySource: RecoverySource.auto.rawValue)) }
            await refreshHealth(days: HealthSync.backfillDays)
        } catch { healthMessage = error.localizedDescription }
    }

    /// Rescores recent days from Apple Health, and copies check-ins into it.
    func refreshHealth(days: Int = 7, quiet: Bool = false) async {
        guard healthSync.connected else { return }
        syncing = true
        defer { syncing = false }
        do {
            try await healthSync.sync(days: days)
            if let checkins: [Checkin] = try? await API.get("checkins", query: ["order": "date.desc", "limit": "30"]) {
                HealthWriter.shared.syncCheckins(checkins)
            }
            healthMessage = nil
            await refresh()
        } catch {
            if !quiet { healthMessage = error.localizedDescription }
        }
    }

    func saveRecoverySettings(_ patch: RecoverySettingsPatch) async {
        do {
            // Look again before adding a row, in case the settings just failed to load.
            if settings.id == nil {
                settings = try await API.get("user_settings", query: ["order": "created_at", "limit": "1"], as: UserSettings.self).first ?? settings
            }
            if let id = settings.id {
                try await API.patch("user_settings", id: id, patch)
            } else {
                try await API.send("POST", "user_settings", body: API.encoder.encode(patch), prefer: "return=minimal")
            }
            let rows: [UserSettings] = try await API.get("user_settings", query: ["order": "created_at", "limit": "1"])
            settings = rows.first ?? settings
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    // MARK: WHOOP

    private struct SyncResult: Decodable {
        var ok: Bool
        var connected: Bool?
        var rows: Int?
        var error: String?
    }

    /// Pulls fresh WHOOP data through the server. `quiet` skips messages (used on launch).
    func syncWhoop(days: Int = 14, quiet: Bool = false) async {
        syncing = true
        defer { syncing = false }
        do {
            let data = try await API.callFunction("whoop-sync", body: ["days": days])
            let r = try JSONDecoder().decode(SyncResult.self, from: data)
            if r.ok, r.connected == true {
                whoopConnected = true
                whoopMessage = nil
                await refresh()
            } else if r.ok {
                whoopConnected = false
                if !quiet { whoopMessage = "WHOOP isn't connected yet." }
            } else if !quiet {
                whoopMessage = r.error ?? "WHOOP sync failed."
            }
        } catch {
            if !quiet { whoopMessage = error.localizedDescription }
        }
    }

    func connectWhoop() async {
        whoopMessage = nil
        if await connector.connect() {
            await syncWhoop(days: 30)
        } else {
            whoopMessage = "WHOOP sign-in didn't finish. Check the WHOOP app setup, then try again."
        }
    }
}
