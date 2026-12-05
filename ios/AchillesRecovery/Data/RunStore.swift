import Foundation
import Observation

@MainActor
@Observable
final class RunStore {
    private static let listColumns = "id,date,started_at,duration_s,distance_m,run_m,walk_m,run_s,plan_run_m,plan_walk_m,plan_rounds,rounds_done,pain,notes,segments,source"
    private static let planKey = "runPlan"
    private static let voiceKey = "runVoiceCues"

    var plan: RunPlan { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(plan), forKey: Self.planKey) } }
    var voiceCues: Bool { didSet { UserDefaults.standard.set(voiceCues, forKey: Self.voiceKey) } }
    var runs: [RunRecord] = []
    /// Runs saved on the phone that have not reached the server yet.
    private(set) var pending: [RunRecord] = []
    var errorMessage: String?
    var loaded = false

    private let pendingURL: URL

    init(pendingURL: URL? = nil) {
        let defaults = UserDefaults.standard
        plan = defaults.data(forKey: Self.planKey).flatMap { try? JSONDecoder().decode(RunPlan.self, from: $0) } ?? RunPlan()
        voiceCues = defaults.object(forKey: Self.voiceKey) as? Bool ?? true
        self.pendingURL = pendingURL ?? URL.applicationSupportDirectory.appending(path: "pending-runs.json")
        pending = (try? Data(contentsOf: self.pendingURL)).flatMap { try? JSONDecoder().decode([RunRecord].self, from: $0) } ?? []
    }

    /// Newest first, with runs still waiting to sync on top.
    var all: [RunRecord] { pending.sorted { $0.startedAt > $1.startedAt } + runs.filter { r in !pending.contains { $0.id == r.id } } }

    func isPending(_ run: RunRecord) -> Bool { pending.contains { $0.id == run.id } }

    /// Metres covered in the last 7 days.
    var weekMeters: Double {
        let from = Day.string(Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date())
        return all.filter { $0.date >= from }.reduce(0) { $0 + $1.distanceM }
    }

    func load() async {
        await syncPending()
        do {
            runs = try await API.get("runs", query: ["select": Self.listColumns, "order": "started_at.desc", "limit": "30"])
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
        loaded = true
    }

    /// Adds every run on or after `day` (yyyy-MM-dd), for the calendar. Keeps runs already loaded.
    func loadRuns(since day: String) async {
        guard let rows: [RunRecord] = try? await API.get("runs", query: [
            "select": Self.listColumns, "date": "gte.\(day)", "order": "started_at.desc", "limit": "500",
        ]) else { return }
        runs = (runs.filter { r in !rows.contains { $0.id == r.id } } + rows).sorted { $0.startedAt > $1.startedAt }
    }

    /// Saves a run. It is written to the phone first, so it survives the app being closed mid-upload,
    /// and is sent again the next time the app loads runs if the network is down.
    func save(_ run: RunRecord, fromWatch: Bool = false) async {
        // The Watch saves its own runs to Health, so the phone must not add a second copy.
        if fromWatch { markFromWatch(run.id) }
        setPending(pending.filter { $0.id != run.id } + [run])
        do {
            try await API.upsert("runs", run, onConflict: "id")
            runs.removeAll { $0.id == run.id }
            runs.insert(run, at: 0)
            runs.sort { $0.startedAt > $1.startedAt }
            setPending(pending.filter { $0.id != run.id })
            errorMessage = nil
            writeToHealth(run)
        } catch {
            errorMessage = "Saved on this phone. It will sync when you are back online."
        }
    }

    func delete(_ run: RunRecord) async {
        if isPending(run) { setPending(pending.filter { $0.id != run.id }); return }
        do {
            try await API.delete("runs", id: run.id)
            runs.removeAll { $0.id == run.id }
            errorMessage = nil
            HealthWriter.shared.deleteRun(run.id)
        } catch { errorMessage = error.localizedDescription }
    }

    /// The route for a run from the list (which is loaded without routes).
    func route(for run: RunRecord) async -> [[Double]] {
        if run.isTreadmill { return [] }
        if let route = all.first(where: { $0.id == run.id })?.route ?? run.route { return route }
        struct Row: Decodable { var route: [[Double]]? }
        let rows: [Row] = (try? await API.get("runs", query: ["id": "eq.\(run.id)", "select": "route"])) ?? []
        let route = rows.first?.route ?? []
        if let i = runs.firstIndex(where: { $0.id == run.id }) { runs[i].route = route }
        return route
    }

    private func syncPending() async {
        for run in pending {
            guard (try? await API.upsert("runs", run, onConflict: "id")) != nil else { continue }
            setPending(pending.filter { $0.id != run.id })
            writeToHealth(run)
        }
    }

    private static let watchRunsKey = "watchRunIDs"

    private func markFromWatch(_ id: String) {
        var ids = UserDefaults.standard.stringArray(forKey: Self.watchRunsKey) ?? []
        if !ids.contains(id) { ids.append(id) }
        UserDefaults.standard.set(Array(ids.suffix(100)), forKey: Self.watchRunsKey)
    }

    private func writeToHealth(_ run: RunRecord) {
        guard !(UserDefaults.standard.stringArray(forKey: Self.watchRunsKey) ?? []).contains(run.id) else { return }
        HealthWriter.shared.save(run: run)
    }

    private func setPending(_ new: [RunRecord]) {
        pending = new
        try? FileManager.default.createDirectory(at: pendingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if new.isEmpty { try? FileManager.default.removeItem(at: pendingURL) }
        else { try? JSONEncoder().encode(new).write(to: pendingURL, options: .atomic) }
    }
}
