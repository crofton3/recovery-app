import Foundation
import WatchConnectivity

/// Builds the small summary the Watch shows. Pure, so it can be tested with fixed inputs.
enum WatchSnapshotBuilder {
    /// Last time's best set for an exercise.
    struct LastSet: Equatable {
        var weight: Double?
        var reps: Int?
    }

    // swiftlint:disable:next function_parameter_count
    static func make(today: RecoveryDaily?, source: RecoveryDaily.Origin, phase: Int, surgeryDate: String?,
                     milestones: [Milestone], waterOz: Int, waterTarget: Int, pain: Int?, swelling: Int?,
                     scheduled: ScheduleItem?, exercises: [Exercise], last: [String: LastSet],
                     runPlan: RunPlan, now: Date = Date()) -> WatchSnapshot {
        let phaseIndex = min(max(phase, 1), RehabPhases.all.count)
        let next = milestones.first { $0.doneAt == nil }
        return WatchSnapshot(
            date: Day.string(now), updatedAt: now,
            source: source.title, scoreName: source.scoreName, loadName: source.loadName,
            score: today?.score, scoreWord: today?.score.map { Readiness.band($0).word },
            load: today?.load, sleepPercent: today?.sleepPerformance, sleepHours: today?.sleepHours,
            phase: phaseIndex, phaseName: RehabPhases.all[phaseIndex - 1].name,
            daysSinceSurgery: surgeryDate.flatMap(Day.parse).map { max(Calendar.current.dateComponents([.day], from: $0, to: now).day ?? 0, 0) },
            waterOz: waterOz, waterTargetOz: waterTarget, pain: pain, swelling: swelling,
            milestone: next.map { WatchMilestone(title: $0.title, targetWeek: $0.targetWeek, phaseName: RehabPhases.all[min(max($0.phase, 1), RehabPhases.all.count) - 1].name) },
            workout: scheduled.map { workout(for: $0, exercises: exercises, last: last) },
            runPlan: runPlan)
    }

    static func workout(for item: ScheduleItem, exercises: [Exercise], last: [String: LastSet]) -> WatchWorkoutPlan {
        let rows: [WatchExercise] = item.entries.compactMap { entry in
            guard let exercise = exercises.first(where: { $0.id == entry.exerciseId }) else { return nil }
            let previous = last[exercise.id]
            // The phone doubles the sets of a one-leg or one-arm exercise, one per side.
            let sides = WeeklyProgram.exercise(entry.plan?.programKey)?.perSide == true ? 2 : 1
            return WatchExercise(id: exercise.id, name: exercise.name, sets: (entry.plan?.sets ?? 3) * sides, reps: entry.plan?.reps ?? previous?.reps ?? 10,
                                 quantityUnit: entry.plan?.quantityUnit ?? "reps", usesWeight: exercise.unit != "bodyweight",
                                 lastWeight: previous?.weight, lastReps: previous?.reps)
        }
        return WatchWorkoutPlan(scheduleItemId: item.id, title: item.title, exercises: rows)
    }
}

/// Talks to the Watch app. The phone stays the source of truth: it saves what the Watch logs, then sends a fresh snapshot.
@MainActor
final class WatchBridge: NSObject {
    static let shared = WatchBridge()

    private var store: AppStore?
    private var train: TrainStore?
    private var achilles: AchillesStore?
    private var runs: RunStore?
    private var ledger: WatchWriteLedger
    private var pending: [WatchWrite]
    private var tail: Task<Void, Never>?
    private var last: [String: WatchSnapshotBuilder.LastSet] = [:]
    private var lastLoadedFor = ""
    private let defaults = UserDefaults.standard

    private override init() {
        ledger = UserDefaults.standard.data(forKey: "watchLedger").flatMap { try? JSONDecoder().decode(WatchWriteLedger.self, from: $0) } ?? WatchWriteLedger()
        pending = UserDefaults.standard.data(forKey: "watchPending").flatMap { try? JSONDecoder().decode([WatchWrite].self, from: $0) } ?? []
        super.init()
    }

    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    /// Call at launch, so a delivery from the Watch can wake the app.
    func start() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    /// Call once the stores exist. Anything the Watch sent while the app was starting is saved now.
    func attach(store: AppStore, train: TrainStore, achilles: AchillesStore, runs: RunStore) {
        self.store = store
        self.train = train
        self.achilles = achilles
        self.runs = runs
        drain()
    }

    // MARK: Phone to Watch

    /// Sends the latest summary. Only the newest matters, and it arrives even if the Watch app is closed.
    func push() {
        guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        Task {
            // Never send a half-loaded summary: it would blank the Watch and drop a lift in progress.
            guard await prepare() else { return }
            send(over: session)
            await refreshLastSets()
        }
    }

    private func send(over session: WCSession) {
        guard let snapshot = currentSnapshot(), let payload = try? WatchCodec.pack(snapshot) else { return }
        try? session.updateApplicationContext(payload)
        // The complications have a small daily budget for this, so it is for the morning score and the check-in only.
        if session.remainingComplicationUserInfoTransfers > 0, shouldRefreshComplications(for: snapshot) {
            session.transferCurrentComplicationUserInfo(payload)
        }
    }

    private var preparing: Task<Bool, Never>?

    /// Loads whatever the summary needs: at launch the tabs haven't, and after midnight the numbers are yesterday's.
    /// True once today's data is in.
    private func prepare() async -> Bool {
        if let preparing { return await preparing.value }
        guard let store, let train, let achilles else { return false }
        let task = Task {
            if store.cleanDay != Day.string() { await store.refresh() }
            if !achilles.loaded || achilles.errorMessage != nil { await achilles.load() }
            if train.exercises.isEmpty { await train.load() }
            return store.cleanDay == Day.string() && achilles.errorMessage == nil
        }
        preparing = task
        defer { preparing = nil }
        return await task.value
    }

    private var complicationKey: String {
        get { defaults.string(forKey: "watchComplicationKey") ?? "" }
        set { defaults.set(newValue, forKey: "watchComplicationKey") }
    }

    private func shouldRefreshComplications(for s: WatchSnapshot) -> Bool {
        let key = "\(s.date)|\(s.score.map { Int($0) } ?? -1)|\(s.pain ?? -1)"
        guard key != complicationKey else { return false }
        complicationKey = key
        return true
    }

    private func currentSnapshot() -> WatchSnapshot? {
        guard let store, let train, let achilles, let runs else { return nil }
        // Only a real workout day goes to the Watch, not the program's run or rest rows.
        let due = WeeklyProgram.dueItem(store.schedule)
        let scheduled = due.flatMap { WeeklyProgram.kind(of: $0) == .workout ? $0 : nil }
        let exercises = train.exercises
        return WatchSnapshotBuilder.make(
            today: store.today, source: store.shownSource, phase: achilles.phase, surgeryDate: achilles.settings.surgeryDate ?? store.settings.surgeryDate,
            milestones: achilles.milestones, waterOz: store.waterOz, waterTarget: store.waterTarget,
            pain: store.achillesLogged ? store.pain : nil, swelling: store.achillesLogged ? store.swelling : nil,
            scheduled: scheduled, exercises: exercises, last: last, runPlan: runs.plan)
    }

    /// Looks up what you lifted last time for today's exercises, once a day, and sends again when it arrives.
    private func refreshLastSets() async {
        guard let store, let train, let due = WeeklyProgram.dueItem(store.schedule), WeeklyProgram.kind(of: due) == .workout else { return }
        let item = due
        let key = "\(Day.string())|\(item.id)"
        guard key != lastLoadedFor, !train.exercises.isEmpty else { return }
        lastLoadedFor = key
        let ids = item.entries.map(\.exerciseId)
        guard !ids.isEmpty else { return }
        let rows: [WorkoutSet] = (try? await API.get("workout_sets", query: [
            "exercise_id": "in.(\(ids.joined(separator: ",")))", "done": "eq.true", "order": "created_at.desc", "limit": "300",
        ])) ?? []
        var found: [String: WatchSnapshotBuilder.LastSet] = [:]
        for id in ids {
            let mine = rows.filter { $0.exerciseId == id }
            guard let latest = mine.first?.sessionId else { continue }
            // The heaviest set from the most recent session.
            let best = mine.filter { $0.sessionId == latest }.max { ($0.weight ?? 0, $0.reps ?? 0) < ($1.weight ?? 0, $1.reps ?? 0) }
            found[id] = WatchSnapshotBuilder.LastSet(weight: best?.weight, reps: best?.reps)
        }
        last = found
        push()
    }

    // MARK: Watch to phone

    fileprivate func receive(_ write: WatchWrite) {
        guard !ledger.contains(write.id), !pending.contains(where: { $0.id == write.id }) else { return }
        pending.append(write)
        savePending()
        drain()
    }

    /// Saves queued writes one at a time, in the order they were made. A write that fails stays queued for the next try.
    func drain() {
        guard store != nil, tail == nil else { return }
        tail = Task { [weak self] in
            guard let self else { return }
            while let write = self.pending.first {
                if self.ledger.contains(write.id) {
                    self.pending.removeFirst()
                    continue
                }
                guard await self.save(write) else { break }
                _ = self.ledger.claim(write.id)
                self.pending.removeFirst()
                self.defaults.set(try? JSONEncoder().encode(self.ledger), forKey: "watchLedger")
            }
            self.savePending()
            self.tail = nil
            self.push()
        }
    }

    private func savePending() {
        if pending.isEmpty { defaults.removeObject(forKey: "watchPending") } else { defaults.set(try? JSONEncoder().encode(pending), forKey: "watchPending") }
    }

    /// Returns true once the write is saved.
    private func save(_ write: WatchWrite) async -> Bool {
        guard let store, let train, let runs else { return false }
        let day = Day.string(write.createdAt)
        switch write.action {
        case .checkin(let pain, let swelling):
            if day != Day.string() { return await store.saveCheckin(pain: pain, swelling: swelling, on: day) }
            store.pain = pain
            store.swelling = swelling
            await store.saveAchilles()
            return store.achillesLogged && store.errorMessage == nil
        case .water(let oz):
            if day != Day.string() { return await store.addWater(oz, on: day) }
            // Add to today's real total, not to zero or to yesterday's.
            if store.cleanDay != day { await store.refresh() }
            guard store.cleanDay == day else { return false }
            await store.addWater(oz)
            return store.errorMessage == nil
        case .startWorkout(let id):
            return await train.startFromWatch(scheduleItemId: id)
        case .logSet(let id, let exerciseId, let index, let weight, let reps):
            return await train.logSetFromWatch(scheduleItemId: id, exerciseId: exerciseId, index: index, weight: weight, reps: reps)
        case .finishWorkout(let id):
            return await train.finishFromWatch(scheduleItemId: id)
        case .run(let record):
            await runs.save(record, fromWatch: true)
            return !runs.isPending(record)
        }
    }
}

extension WatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.push() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Switching to a new Watch: start again so the new one is served.
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.push() }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let write = WatchCodec.write(from: userInfo) else { return }
        Task { @MainActor in self.receive(write) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in self.push() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        // The Watch asks for a fresh snapshot when it opens.
        Task { @MainActor in
            self.push()
            replyHandler([:])
        }
    }
}
