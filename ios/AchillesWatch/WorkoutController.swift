import CoreLocation
import Foundation
import HealthKit
import Observation
import WatchKit

/// Runs a workout on the Watch: an HKWorkoutSession keeps the app alive with the screen off and collects heart rate,
/// distance and energy. For a run, the shared RunEngine turns distance into run/walk changes, and each change is a haptic.
@MainActor
@Observable
final class WorkoutController: NSObject {
    enum Kind { case run, strength }
    enum Phase { case idle, starting, running, paused, ended }

    private(set) var phase: Phase = .idle
    private(set) var kind: Kind = .run
    private(set) var heartRate = 0.0
    private(set) var distanceMeters = 0.0
    private(set) var activeKcal = 0.0
    private(set) var engine = RunEngine(plan: RunPlan())
    private(set) var errorMessage: String?
    /// Fires once a few metres before the interval changes.
    @ObservationIgnored private var warned = false

    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var routeBuilder: HKWorkoutRouteBuilder?
    @ObservationIgnored private let locations = CLLocationManager()
    @ObservationIgnored private var route: [[Double]] = []
    @ObservationIgnored private var startedAt: Date?
    @ObservationIgnored private var lastDistance = 0.0
    @ObservationIgnored private var finished: CheckedContinuation<HKWorkout?, Never>?

    /// Closest approach, in metres, at which the countdown tap fires.
    static let warnMeters = 15.0

    var isActive: Bool { phase == .running || phase == .paused || phase == .starting }

    /// Active seconds, with pauses left out.
    func elapsed() -> TimeInterval { builder?.elapsedTime ?? 0 }

    // MARK: Permission

    func requestAccess() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute(),
                                        HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning)]
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning)]
        do {
            try await store.requestAuthorization(toShare: share, read: read)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: Start and stop

    func startRun(plan: RunPlan) async {
        engine = RunEngine(plan: plan)
        warned = false
        await begin(.run)
    }

    func startStrength() async { await begin(.strength) }

    private func begin(_ kind: Kind) async {
        guard phase == .idle || phase == .ended else { return }
        self.kind = kind
        errorMessage = nil
        heartRate = 0
        distanceMeters = 0
        activeKcal = 0
        lastDistance = 0
        route = []
        phase = .starting
        guard await requestAccess() else {
            phase = .idle
            errorMessage = errorMessage ?? "Health isn't available on this Watch."
            return
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = kind == .run ? .running : .traditionalStrengthTraining
        configuration.locationType = kind == .run ? .outdoor : .indoor
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            let start = Date()
            startedAt = start
            session.startActivity(with: start)
            try await builder.beginCollection(at: start)
            if kind == .run { startLocation() }
            phase = .running
            WKInterfaceDevice.current().play(.start)
        } catch {
            phase = .idle
            errorMessage = error.localizedDescription
        }
    }

    func pause() {
        guard phase == .running else { return }
        session?.pause()
    }

    func resume() {
        guard phase == .paused else { return }
        session?.resume()
    }

    /// Stops the session and saves the workout to Health. Returns it once saved.
    @discardableResult
    func end() async -> HKWorkout? {
        guard let session, isActive else { return nil }
        let workout: HKWorkout? = await withCheckedContinuation { continuation in
            finished = continuation
            session.stopActivity(with: Date())
        }
        locations.stopUpdatingLocation()
        phase = .ended
        WKInterfaceDevice.current().play(.stop)
        return workout
    }

    /// The run, ready to send to the phone. Nil for a strength workout or when nothing was recorded.
    func runRecord(pain: Int?) -> RunRecord? {
        guard kind == .run, let startedAt else { return nil }
        let total = elapsed()
        var record = RunRecord.make(plan: engine.plan, segments: engine.segments(elapsed: total), route: route, startedAt: startedAt, elapsed: total)
        record.pain = pain
        return record
    }

    func reset() {
        session = nil
        builder = nil
        routeBuilder = nil
        phase = .idle
    }

    // MARK: Location

    private func startLocation() {
        locations.delegate = self
        locations.desiredAccuracy = kCLLocationAccuracyBest
        locations.activityType = .fitness
        locations.requestWhenInUseAuthorization()
        routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        locations.startUpdatingLocation()
    }

    // MARK: Samples

    /// Called with each update of the live statistics.
    fileprivate func update(distance: Double?, heartRate: Double?, kcal: Double?) {
        if let heartRate { self.heartRate = heartRate }
        if let kcal { activeKcal = kcal }
        guard let distance, kind == .run, phase == .running else { return }
        let delta = max(distance - lastDistance, 0)
        lastDistance = distance
        distanceMeters = distance
        let events = engine.advance(meters: delta, elapsed: elapsed())
        for event in events {
            warned = false
            play(event)
        }
        if events.isEmpty, !warned, let remaining = engine.remaining, remaining <= Self.warnMeters, !engine.planComplete {
            warned = true
            WKInterfaceDevice.current().play(.click)
        }
    }

    /// Run and walk feel different on the wrist, so you can tell them apart without looking.
    private func play(_ event: RunEngine.Event) {
        let device = WKInterfaceDevice.current()
        switch event {
        case .run: device.play(.directionUp)
        case .walk: device.play(.directionDown)
        case .planComplete: device.play(.success)
        }
    }
}

extension WorkoutController: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            switch toState {
            case .paused: self.phase = .paused
            case .running where self.phase == .paused: self.phase = .running
            case .stopped: await self.finish(at: date)
            default: break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.errorMessage = error.localizedDescription
            // A failed session never reports "stopped", so don't leave End waiting for it.
            self.finished?.resume(returning: nil)
            self.finished = nil
        }
    }

    private func finish(at date: Date) async {
        var workout: HKWorkout?
        do {
            try await builder?.endCollection(at: date)
            workout = try await builder?.finishWorkout()
            if let workout, let routeBuilder, !route.isEmpty { _ = try await routeBuilder.finishRoute(with: workout, metadata: nil) }
        } catch {
            errorMessage = error.localizedDescription
        }
        session?.end()
        finished?.resume(returning: workout)
        finished = nil
    }
}

extension WorkoutController: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        var distance: Double?
        var heartRate: Double?
        var kcal: Double?
        for case let type as HKQuantityType in collectedTypes {
            let statistics = workoutBuilder.statistics(for: type)
            switch type {
            case HKQuantityType(.distanceWalkingRunning):
                distance = statistics?.sumQuantity()?.doubleValue(for: .meter())
            case HKQuantityType(.heartRate):
                heartRate = statistics?.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
            case HKQuantityType(.activeEnergyBurned):
                kcal = statistics?.sumQuantity()?.doubleValue(for: .kilocalorie())
            default:
                break
            }
        }
        Task { @MainActor in self.update(distance: distance, heartRate: heartRate, kcal: kcal) }
    }
}

extension WorkoutController: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let usable = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= GPSFilter.maxAccuracy }
        Task { @MainActor in
            guard self.phase == .running else { return }
            try? await self.routeBuilder?.insertRouteData(usable)
            for location in usable {
                self.route.append([(location.coordinate.latitude * 100_000).rounded() / 100_000, (location.coordinate.longitude * 100_000).rounded() / 100_000])
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
