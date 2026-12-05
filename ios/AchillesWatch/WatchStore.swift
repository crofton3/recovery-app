import Foundation
import Observation
import WatchConnectivity
import WidgetKit

/// Where a lift stands, kept on the Watch so a relaunch picks up where you were.
struct LiftProgress: Codable, Equatable {
    struct Logged: Codable, Equatable {
        var weight: Double?
        var reps: Int?
    }

    var scheduleItemId: String
    var started = Date()
    /// Sets logged so far, by exercise id.
    var logged: [String: [Logged]] = [:]

    func done(_ exercise: WatchExercise) -> Int { logged[exercise.id]?.count ?? 0 }

    /// The first exercise that still has sets to do.
    func next(in plan: WatchWorkoutPlan) -> WatchExercise? { plan.exercises.first { done($0) < $0.sets } }
}

/// The Watch's side of the link to the phone. It holds the latest snapshot, applies what you log right away,
/// and queues each action for the phone, which saves it and sends a fresh snapshot back.
@MainActor
@Observable
final class WatchStore: NSObject {
    private static let sentKey = "sentWrites"
    private static let liftKey = "liftProgress"

    private(set) var snapshot: WatchSnapshot?
    private(set) var phoneReachable = false
    private(set) var lift: LiftProgress?
    /// Writes sent but maybe not yet in a snapshot from the phone.
    @ObservationIgnored private var sent: [WatchWrite]

    override init() {
        sent = UserDefaults.standard.data(forKey: Self.sentKey).flatMap { try? WatchCodec.decoder.decode([WatchWrite].self, from: $0) } ?? []
        super.init()
        lift = UserDefaults.standard.data(forKey: Self.liftKey).flatMap { try? JSONDecoder().decode(LiftProgress.self, from: $0) }
        snapshot = WatchSnapshotStore.load()
        #if DEBUG
        if DemoLaunch.screen != nil {
            snapshot = DemoLaunch.snapshot
            lift = DemoLaunch.screen == "workout-set" ? DemoLaunch.liftInProgress : nil
        }
        #endif
    }

    /// Today's values, with anything from an earlier day cleared.
    var today: WatchSnapshot? { snapshot?.forToday() }

    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    func start() {
        #if DEBUG
        if DemoLaunch.screen != nil { return }
        #endif
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    /// Asks the phone for a fresh snapshot, when it can be reached.
    func refresh() {
        guard let session, session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(["refresh": true], replyHandler: nil, errorHandler: nil)
    }

    // MARK: Logging

    /// Applies the action here at once, then queues it for the phone. It is delivered even if the phone is out of range.
    func send(_ action: WatchWrite.Action) {
        let write = WatchWrite(action)
        snapshot?.apply(action)
        if let snapshot { WatchSnapshotStore.save(snapshot) }
        sent.append(write)
        sent = Array(sent.suffix(50))
        persistSent()
        if let payload = try? WatchCodec.pack(write) { session?.transferUserInfo(payload) }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func persistSent() {
        UserDefaults.standard.set(try? WatchCodec.encoder.encode(sent), forKey: Self.sentKey)
    }

    // MARK: Lifting

    func startLift(_ plan: WatchWorkoutPlan) {
        lift = LiftProgress(scheduleItemId: plan.scheduleItemId)
        saveLift()
        send(.startWorkout(scheduleItemId: plan.scheduleItemId))
    }

    func logSet(_ exercise: WatchExercise, weight: Double?, reps: Int?) {
        guard var current = lift else { return }
        let index = current.done(exercise)
        current.logged[exercise.id, default: []].append(.init(weight: weight, reps: reps))
        lift = current
        saveLift()
        send(.logSet(scheduleItemId: current.scheduleItemId, exerciseId: exercise.id, index: index, weight: weight, reps: reps))
    }

    func finishLift() {
        guard let current = lift else { return }
        send(.finishWorkout(scheduleItemId: current.scheduleItemId))
        lift = nil
        saveLift()
    }

    private func saveLift() {
        if let lift { UserDefaults.standard.set(try? JSONEncoder().encode(lift), forKey: Self.liftKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.liftKey) }
    }

    // MARK: From the phone

    fileprivate func receive(_ payload: [String: Any]) {
        // The two delivery routes can arrive out of order, so an older summary never replaces a newer one.
        guard var new = WatchCodec.snapshot(from: payload), new.updatedAt >= (snapshot?.updatedAt ?? .distantPast) else { return }
        // Anything logged after the phone built this snapshot isn't in it yet.
        for write in sent where write.createdAt > new.updatedAt { new.apply(write.action) }
        sent.removeAll { $0.createdAt <= new.updatedAt }
        persistSent()
        snapshot = new
        WatchSnapshotStore.save(new)
        // The workout in progress is no longer today's if the plan changed.
        if let current = lift, new.workout?.scheduleItemId != current.scheduleItemId, new.date == Day.string() {
            lift = nil
            saveLift()
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension WatchStore: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        Task { @MainActor in
            if !context.isEmpty { self.receive(context) }
            self.phoneReachable = session.isReachable
            self.refresh()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.phoneReachable = session.isReachable
            self.refresh()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in self.receive(applicationContext) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        // The phone sends the complication snapshot this way.
        Task { @MainActor in self.receive(userInfo) }
    }
}
