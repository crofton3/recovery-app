import CoreLocation
import Foundation
import HealthKit

/// The only file that talks to HealthKit.
final class HealthKitService: HealthSource {
    static let shared = HealthKitService()

    let store = HKHealthStore()
    private let anchorKey = "healthWorkoutAnchor"
    private var observers: [HKObserverQuery] = []

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    // MARK: Permission

    private var readTypes: Set<HKObjectType> {
        let quantities: [HKQuantityTypeIdentifier] = [
            .heartRateVariabilitySDNN, .restingHeartRate, .activeEnergyBurned, .appleExerciseTime, .stepCount, .vo2Max,
            .walkingSpeed, .walkingStepLength, .walkingAsymmetryPercentage, .walkingDoubleSupportPercentage, .bodyMass,
        ]
        var types: Set<HKObjectType> = Set(quantities.map { HKQuantityType($0) })
        types.insert(HKCategoryType(.sleepAnalysis))
        types.insert(HKObjectType.workoutType())
        if #available(iOS 18.0, *) {
            types.insert(HKQuantityType(.workoutEffortScore))
            types.insert(HKQuantityType(.estimatedWorkoutEffortScore))
        }
        return types
    }

    private var writeTypes: Set<HKSampleType> {
        var types: Set<HKSampleType> = Set(HealthQuantity.Kind.allCases.map { Self.type($0) })
        types.formUnion([HKObjectType.workoutType(), HKSeriesType.workoutRoute(),
                         HKQuantityType(.distanceWalkingRunning)])
        return types
    }

    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: writeTypes, read: readTypes)
    }

    // MARK: Reading

    func samples(from: Date, to: Date) async throws -> HealthSamples {
        var out = HealthSamples()
        out.sleep = try await sleep(from: from, to: to)
        out.hrv = try await quantities(.heartRateVariabilitySDNN, from: from, to: to)
            .map { HealthReading(date: $0.startDate, value: $0.quantity.doubleValue(for: .secondUnit(with: .milli))) }
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        out.restingHeartRate = try await daily(.restingHeartRate, .discreteAverage, perMinute, from: from, to: to)
        out.activeKcal = try await daily(.activeEnergyBurned, .cumulativeSum, .kilocalorie(), from: from, to: to)
        out.exerciseMin = try await daily(.appleExerciseTime, .cumulativeSum, .minute(), from: from, to: to)
        out.steps = try await daily(.stepCount, .cumulativeSum, .count(), from: from, to: to)
        let speed = HKUnit.meter().unitDivided(by: .second())
        out.walkingSpeed = try await daily(.walkingSpeed, .discreteAverage, speed, from: from, to: to)
        out.walkingStepLength = try await daily(.walkingStepLength, .discreteAverage, .meter(), from: from, to: to)
        // HealthKit percentages are fractions.
        out.walkingAsymmetry = try await daily(.walkingAsymmetryPercentage, .discreteAverage, .percent(), from: from, to: to).mapValues { $0 * 100 }
        out.walkingDoubleSupport = try await daily(.walkingDoubleSupportPercentage, .discreteAverage, .percent(), from: from, to: to).mapValues { $0 * 100 }
        let vo2 = HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))
        out.vo2max = try await daily(.vo2Max, .discreteAverage, vo2, from: from, to: to)
        // Latest weight each day, leaving out what this app wrote itself.
        for sample in try await quantities(.bodyMass, from: from, to: to) where !isOwn(sample) {
            out.bodyMassLb[Day.string(sample.startDate)] = sample.quantity.doubleValue(for: .pound())
        }
        out.workouts = try await workouts(from: from, to: to)
        return out
    }

    /// Written by this app, or by its Watch app (whose bundle ID starts with the phone's).
    private func isOwn(_ sample: HKSample) -> Bool {
        guard let own = Bundle.main.bundleIdentifier else { return false }
        let source = sample.sourceRevision.source.bundleIdentifier
        return source == own || source.hasPrefix(own + ".")
    }

    private func range(_ from: Date, _ to: Date) -> NSPredicate { HKQuery.predicateForSamples(withStart: from, end: to) }

    private func quantities(_ id: HKQuantityTypeIdentifier, from: Date, to: Date) async throws -> [HKQuantitySample] {
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id), predicate: range(from, to))],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store)
    }

    /// One value per day. HealthKit's statistics already avoid counting the phone and Watch twice.
    private func daily(_ id: HKQuantityTypeIdentifier, _ options: HKStatisticsOptions, _ unit: HKUnit,
                       from: Date, to: Date) async throws -> [String: Double] {
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: range(from, to)), options: options,
            anchorDate: Calendar.current.startOfDay(for: from), intervalComponents: DateComponents(day: 1))
        let result = try await query.result(for: store)
        var days: [String: Double] = [:]
        for statistics in result.statistics() {
            let quantity = options.contains(.cumulativeSum) ? statistics.sumQuantity() : statistics.averageQuantity()
            if let quantity { days[Day.string(statistics.startDate)] = quantity.doubleValue(for: unit) }
        }
        return days
    }

    private func sleep(from: Date, to: Date) async throws -> [SleepSample] {
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: range(from, to))],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store).compactMap { sample in
            let stage: SleepStage
            switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
            case .inBed: stage = .inBed
            case .awake: stage = .awake
            case .asleepCore: stage = .core
            case .asleepDeep: stage = .deep
            case .asleepREM: stage = .rem
            case .asleepUnspecified: stage = .asleep
            default: return nil
            }
            return SleepSample(start: sample.startDate, end: sample.endDate, stage: stage)
        }
    }

    private func workouts(from: Date, to: Date) async throws -> [WorkoutSample] {
        let query = HKSampleQueryDescriptor(predicates: [.workout(range(from, to))], sortDescriptors: [SortDescriptor(\.startDate)])
        var out: [WorkoutSample] = []
        for workout in try await query.result(for: store) {
            let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            out.append(WorkoutSample(id: workout.uuid.uuidString.lowercased(), start: workout.startDate, end: workout.endDate,
                                     name: Self.workoutNames[workout.workoutActivityType] ?? "Workout", kcal: energy,
                                     effort: await effort(workout), fromThisApp: isOwn(workout)))
        }
        return out
    }

    /// The effort the user gave a workout, else the Watch's estimate. Needs watchOS 11 and iOS 18.
    private func effort(_ workout: HKWorkout) async -> Double? {
        guard #available(iOS 18.0, *) else { return nil }
        let related = HKQuery.predicateForWorkoutEffortSamplesRelated(workout: workout, activity: nil)
        for id in [HKQuantityTypeIdentifier.workoutEffortScore, .estimatedWorkoutEffortScore] {
            let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id), predicate: related)],
                                                sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
            if let sample = try? await query.result(for: store).first { return sample.quantity.doubleValue(for: .appleEffortScore()) }
        }
        return nil
    }

    private static let workoutNames: [HKWorkoutActivityType: String] = [
        .running: "Run", .walking: "Walk", .cycling: "Cycling", .swimming: "Swim", .hiking: "Hike", .yoga: "Yoga",
        .pilates: "Pilates", .rowing: "Rowing", .elliptical: "Elliptical", .traditionalStrengthTraining: "Strength training",
        .functionalStrengthTraining: "Strength training", .highIntensityIntervalTraining: "Intervals",
        .coreTraining: "Core training", .cooldown: "Cooldown",
    ]

    // MARK: Changes

    func workoutChanges() async throws -> WorkoutChanges {
        let saved = UserDefaults.standard.data(forKey: anchorKey)
            .flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let query = HKAnchoredObjectQueryDescriptor(predicates: [.workout()], anchor: saved)
        let result = try await query.result(for: store)
        // The first look returns all of history, which the connect backfill already covers.
        let earliest = saved == nil ? nil : result.addedSamples.map(\.startDate).min()
        let deleted = saved != nil && !result.deletedObjects.isEmpty
        let anchor = result.newAnchor
        let key = anchorKey
        return WorkoutChanges(earliestAdded: earliest, deleted: deleted) {
            let data = try? NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func observe(_ onChange: @escaping () async -> Void) {
        let types: [HKSampleType] = [
            HKQuantityType(.heartRateVariabilitySDNN), HKQuantityType(.restingHeartRate),
            HKCategoryType(.sleepAnalysis), HKObjectType.workoutType(),
        ]
        for type in types {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                guard error == nil else { completion(); return }
                Task {
                    await onChange()
                    completion()
                }
            }
            store.execute(query)
            observers.append(query)
            store.enableBackgroundDelivery(for: type, frequency: .hourly) { _, _ in }
        }
    }
}

// MARK: Writing

extension HealthKitService: HealthSink {
    static func type(_ kind: HealthQuantity.Kind) -> HKQuantityType {
        switch kind {
        case .energy: HKQuantityType(.dietaryEnergyConsumed)
        case .protein: HKQuantityType(.dietaryProtein)
        case .carbs: HKQuantityType(.dietaryCarbohydrates)
        case .fat: HKQuantityType(.dietaryFatTotal)
        case .water: HKQuantityType(.dietaryWater)
        case .bodyMass: HKQuantityType(.bodyMass)
        case .waist: HKQuantityType(.waistCircumference)
        }
    }

    private static func unit(_ kind: HealthQuantity.Kind) -> HKUnit {
        switch kind {
        case .energy: .kilocalorie()
        case .protein, .carbs, .fat: .gram()
        case .water: .fluidOunceUS()
        case .bodyMass: .pound()
        case .waist: .inch()
        }
    }

    /// HealthKit replaces a sample that has the same identifier and a lower version.
    private func metadata(_ id: String) -> [String: Any] {
        [HKMetadataKeySyncIdentifier: id, HKMetadataKeySyncVersion: Int(Date().timeIntervalSince1970 * 1000)]
    }

    private func matching(_ ids: [String]) -> NSPredicate {
        HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: ids)
    }

    func save(_ quantities: [HealthQuantity]) async throws {
        // Types the user said no to would fail the whole batch.
        let samples = quantities.filter { store.authorizationStatus(for: Self.type($0.kind)) == .sharingAuthorized }.map { q in
            HKQuantitySample(type: Self.type(q.kind), quantity: HKQuantity(unit: Self.unit(q.kind), doubleValue: q.value),
                             start: q.date, end: q.date, metadata: metadata(q.id))
        }
        if !samples.isEmpty { try await store.save(samples) }
    }

    func delete(ids: [String], kinds: Set<HealthQuantity.Kind>) async throws {
        for kind in kinds { try await remove(Self.type(kind), ids: ids) }
    }

    private func remove(_ type: HKSampleType, ids: [String]) async throws {
        guard store.authorizationStatus(for: type) == .sharingAuthorized else { return }
        _ = try await store.deleteObjects(of: type, predicate: matching(ids))
    }

    func save(_ record: HealthWorkoutRecord) async throws {
        guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else { return }
        try await deleteWorkout(id: record.id)
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = record.activity == .run ? .running : .traditionalStrengthTraining
        configuration.locationType = record.activity == .run ? .outdoor : .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        try await builder.beginCollection(at: record.start)
        let distanceType = HKQuantityType(.distanceWalkingRunning)
        if let meters = record.distanceM, meters > 0, store.authorizationStatus(for: distanceType) == .sharingAuthorized {
            let distance = HKQuantitySample(type: distanceType, quantity: HKQuantity(unit: .meter(), doubleValue: meters),
                                            start: record.start, end: record.end, metadata: metadata(record.id + "-distance"))
            try await builder.addSamples([distance])
        }
        try await builder.addMetadata(metadata(record.id))
        try await builder.endCollection(at: record.end)
        guard let workout = try await builder.finishWorkout() else { return }
        try await addRoute(record, to: workout)
    }

    private func addRoute(_ record: HealthWorkoutRecord, to workout: HKWorkout) async throws {
        let points = record.route.filter { $0.count == 2 }
        guard points.count > 1, store.authorizationStatus(for: HKSeriesType.workoutRoute()) == .sharingAuthorized else { return }
        // The saved route is thinned and has no times, so they are spread evenly across the run.
        let step = record.end.timeIntervalSince(record.start) / Double(points.count - 1)
        let locations = points.enumerated().map { i, p in
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: p[0], longitude: p[1]), altitude: 0,
                       horizontalAccuracy: 25, verticalAccuracy: -1, timestamp: record.start.addingTimeInterval(Double(i) * step))
        }
        let route = HKWorkoutRouteBuilder(healthStore: store, device: .local())
        try await route.insertRouteData(locations)
        _ = try await route.finishRoute(with: workout, metadata: metadata(record.id + "-route"))
    }

    func deleteWorkout(id: String) async throws {
        // A route or distance that won't delete mustn't stop the workout itself being removed.
        try? await remove(HKSeriesType.workoutRoute(), ids: [id + "-route"])
        try? await remove(HKQuantityType(.distanceWalkingRunning), ids: [id + "-distance"])
        try await remove(HKObjectType.workoutType(), ids: [id])
    }
}
