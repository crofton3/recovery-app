import Foundation
import Testing
@testable import AchillesRecovery

private final class FakeSource: HealthSource {
    var isAvailable = true
    var data = HealthSamples()
    var earliestNew: Date?
    var deleted = false
    var failure: Error?
    var requested: (from: Date, to: Date)?
    var committed = 0

    func requestAuthorization() async throws {}
    func samples(from: Date, to: Date) async throws -> HealthSamples {
        if let failure { throw failure }
        requested = (from, to)
        return data
    }
    func workoutChanges() async throws -> WorkoutChanges {
        WorkoutChanges(earliestAdded: earliestNew, deleted: deleted) { self.committed += 1 }
    }
    func observe(_ onChange: @escaping () async -> Void) {}
}

private final class FakeSink: HealthSink {
    var saved: [HealthQuantity] = []
    var deleted: [String] = []
    var workouts: [HealthWorkoutRecord] = []
    var deletedWorkouts: [String] = []

    func save(_ quantities: [HealthQuantity]) async throws { saved += quantities }
    func delete(ids: [String], kinds: Set<HealthQuantity.Kind>) async throws { deleted += ids }
    func save(_ workout: HealthWorkoutRecord) async throws { workouts.append(workout) }
    func deleteWorkout(id: String) async throws { deletedWorkouts.append(id) }
}

private func preferences(connected: Bool = true) -> HealthPreferences {
    let p = HealthPreferences(defaults: UserDefaults(suiteName: "health-\(UUID().uuidString)")!)
    p.connected = connected
    return p
}

private let calendar = Calendar.current

/// Twelve made-up days ending on `last`: a night's sleep, one HRV reading and some activity each.
private func fixture(ending last: Date) -> HealthSamples {
    var data = HealthSamples()
    for ago in 0..<12 {
        let day = calendar.date(byAdding: .day, value: -ago, to: calendar.startOfDay(for: last))!
        let key = Day.string(day)
        data.sleep.append(SleepSample(start: day.addingTimeInterval(-3600), end: day.addingTimeInterval(6 * 3600), stage: .core))
        data.hrv.append(HealthReading(date: day.addingTimeInterval(3 * 3600), value: ago.isMultiple(of: 2) ? 46 : 54))
        data.restingHeartRate[key] = 52
        data.activeKcal[key] = 500
        data.steps[key] = 6000
    }
    let day = calendar.startOfDay(for: last)
    data.workouts = [
        WorkoutSample(id: "other", start: day.addingTimeInterval(9 * 3600), end: day.addingTimeInterval(10 * 3600),
                      name: "Swim", kcal: 250.4, effort: 7, fromThisApp: false),
        WorkoutSample(id: "ours", start: day.addingTimeInterval(11 * 3600), end: day.addingTimeInterval(12 * 3600),
                      name: "Run", kcal: nil, effort: nil, fromThisApp: true),
    ]
    return data
}

struct HealthSummarizerTests {
    @Test func scoresEachDayAgainstTheDaysBeforeIt() throws {
        let last = try #require(Day.parse("2026-03-20"))
        let first = calendar.date(byAdding: .day, value: -11, to: last)!
        let rows = HealthSummarizer.days(fixture(ending: last), from: first, through: last, baseNeed: 8)
        #expect(rows.count == 12)
        #expect(rows.prefix(7).allSatisfy { $0.readiness == nil })
        #expect(rows.dropFirst(7).allSatisfy { $0.readiness != nil })
        #expect(rows[3].baselineNights == 3)
        let today = try #require(rows.last)
        #expect(today.date == "2026-03-20")
        #expect(today.sleepHours == 7)
        // Only workouts from elsewhere are listed, but both add to the load.
        #expect(today.workouts == [HealthWorkout(id: "other", name: "Swim", minutes: 60, kcal: 250)])
        #expect(try #require(today.load) > rows[10].load ?? 0)
    }

    @Test func anEmptyDayHasNothingToSave() {
        #expect(!HealthDaily(date: "2026-03-01", baselineNights: 0, sleepNeedHours: 8, workouts: []).hasData)
        #expect(HealthDaily(date: "2026-03-01", steps: 10).hasData)
    }
}

struct HealthDailyEncodingTests {
    @Test func missingMetricsAreSentAsNulls() throws {
        let row = HealthDaily(date: "2026-03-01", steps: 10, syncedAt: "2026-03-01T12:00:00Z")
        let object = try #require(try JSONSerialization.jsonObject(with: API.encoder.encode(row)) as? [String: Any])
        // One key per property, so a new one can't be left out of the upsert.
        #expect(object.count == Mirror(reflecting: row).children.count)
        #expect(object["sleep_hours"] is NSNull && object["hrv_sdnn"] is NSNull && object["readiness"] is NSNull)
        #expect(object["steps"] as? Int == 10)
        #expect((object["workouts"] as? [Any])?.isEmpty == true)
    }
}

/// Rows saved by a sync, keyed by date like the table.
private final class FakeDatabase {
    var rows: [String: HealthDaily] = [:]
    var database: HealthDatabase {
        HealthDatabase(sleepNeedHours: { 8 }, save: { self.rows[$0.date] = $0 })
    }
}

@MainActor
struct HealthSyncTests {
    private let now = Day.parse("2026-05-20")!.addingTimeInterval(14 * 3600)
    private let source = FakeSource()
    private let saved = FakeDatabase()

    private func makeSync(connected: Bool = true) -> HealthSync {
        HealthSync(source: source, preferences: preferences(connected: connected), database: saved.database)
    }

    @Test func savesOneRowPerDayWithData() async throws {
        source.data = fixture(ending: now)
        #expect(try await makeSync().sync(days: 5, now: now) == 5)
        #expect(saved.rows.count == 5)
        let today = try #require(saved.rows["2026-05-20"])
        #expect(today.readiness != nil && today.workouts?.count == 1 && today.syncedAt != nil)
        // Enough earlier days are read to build the baseline.
        let from = try #require(source.requested?.from)
        #expect(now.timeIntervalSince(from) > Double(5 + Readiness.baselineDays) * 86_400)
        #expect(source.committed == 1)
    }

    @Test func aBackfilledWorkoutWidensTheRange() async throws {
        source.data = fixture(ending: now)
        source.earliestNew = calendar.date(byAdding: .day, value: -8, to: now)
        #expect(try await makeSync().sync(days: 2, now: now) == 9)
    }

    @Test func aDeletedWorkoutRescoresTheWholeHistory() async throws {
        source.data = fixture(ending: now)
        source.deleted = true
        try await makeSync().sync(days: 2, now: now)
        // Every day with data is saved again, not just the last two.
        #expect(saved.rows.count == 12)
        let from = try #require(source.requested?.from)
        #expect(now.timeIntervalSince(from) > Double(HealthSync.backfillDays + Readiness.baselineDays) * 86_400)
        #expect(source.committed == 1)
    }

    @Test func aFailedReadSavesNothing() async {
        struct Locked: Error {}
        source.failure = Locked()
        await #expect(throws: Locked.self) { try await makeSync().sync(days: 5, now: now) }
        #expect(source.committed == 0 && saved.rows.isEmpty)
    }

    @Test func doesNothingUntilConnected() async throws {
        let sync = makeSync(connected: false)
        #expect(try await sync.sync(days: 5, now: now) == 0)
        #expect(source.requested == nil)
        try await sync.connect()
        #expect(sync.connected)
    }
}

@MainActor
struct HealthWriterTests {
    private func food(_ id: String, _ name: String, calories: Int, protein: Int) -> DailyLog {
        DailyLog(id: id, date: "2026-03-01", itemName: name, calories: calories, protein: protein)
    }

    @Test func writesOneSamplePerValue() async {
        let sink = FakeSink()
        let writer = HealthWriter(sink: sink, preferences: preferences())
        writer.syncFood(date: "2026-03-01", logs: [food("a", "Toast", calories: 200, protein: 0)])
        await writer.flush()
        #expect(sink.saved.map(\.id) == ["food-a-energy"])
        #expect(sink.deleted.contains("food-a-protein"))
    }

    @Test func anEndOfDayTotalReplacesTheFoods() async {
        let sink = FakeSink()
        let writer = HealthWriter(sink: sink, preferences: preferences())
        writer.syncFood(date: "2026-03-01", logs: [food("a", "Toast", calories: 200, protein: 8),
                                                   food("b", FuelMath.endOfDayName, calories: 2000, protein: 100)], removed: ["old"])
        await writer.flush()
        #expect(Set(sink.saved.map(\.id)) == ["food-b-energy", "food-b-protein"])
        #expect(sink.deleted.contains("food-a-energy") && sink.deleted.contains("food-old-energy"))
    }

    @Test func switchingACategoryOffStopsWritesButNotDeletes() async {
        let sink = FakeSink()
        let p = preferences()
        p.setWrites(.food, false)
        p.setWrites(.runs, false)
        let writer = HealthWriter(sink: sink, preferences: p)
        writer.syncFood(date: "2026-03-01", logs: [], removed: ["a"])
        writer.save(run: .treadmill(finishedAt: Date(), distanceM: 1000, durationS: 600))
        writer.deleteRun("r1")
        await writer.flush()
        #expect(sink.saved.isEmpty && sink.workouts.isEmpty)
        #expect(sink.deleted.contains("food-a-energy"))
        #expect(sink.deletedWorkouts == ["run-r1"])
    }

    @Test func nothingHappensBeforeHealthIsConnected() async {
        let sink = FakeSink()
        let writer = HealthWriter(sink: sink, preferences: preferences(connected: false))
        writer.syncWater(date: "2026-03-01", ounces: 16)
        writer.deleteSession("s")
        await writer.flush()
        #expect(sink.saved.isEmpty && sink.deletedWorkouts.isEmpty)
    }

    @Test func waterAndCheckinsKeepStableIds() async {
        let sink = FakeSink()
        let writer = HealthWriter(sink: sink, preferences: preferences())
        writer.syncWater(date: "2026-03-01", ounces: 24)
        writer.syncCheckins([Checkin(id: "c", date: "2026-03-01", bodyWeight: 150, waist: nil)])
        writer.syncWater(date: "2026-03-01", ounces: 0)
        await writer.flush()
        #expect(sink.saved.map(\.id) == ["water-2026-03-01", "checkin-c-weight"])
        #expect(sink.deleted == ["water-2026-03-01"])
    }

    @Test func writesGPSRunsAndStrengthSessionsButNotTreadmillRuns() async {
        let sink = FakeSink()
        let writer = HealthWriter(sink: sink, preferences: preferences())
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let run = RunRecord.make(plan: RunPlan(), segments: [RunSegment(kind: .run, meters: 800, seconds: 300)],
                                 route: [[1, 2], [1.001, 2]], startedAt: start, elapsed: 300)
        writer.save(run: run)
        writer.save(run: .treadmill(finishedAt: start, distanceM: 1000, durationS: 600))
        let session = WorkoutSession(id: "s", date: "2023-11-14", title: "Lift", startedAt: ISO8601DateFormatter().string(from: start))
        writer.save(session: session, completedAt: start.addingTimeInterval(1800))
        // Left open overnight, so its length means nothing.
        writer.save(session: session, completedAt: start.addingTimeInterval(20 * 3600))
        await writer.flush()
        #expect(sink.workouts.map(\.id) == ["run-\(run.id)", "session-s"])
        #expect(sink.workouts.first?.distanceM == 800 && sink.workouts.first?.route.count == 2)
    }
}
