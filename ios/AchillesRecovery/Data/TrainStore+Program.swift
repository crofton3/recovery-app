import Foundation

/// Writes only the observation, so saving a review never touches the logged load or reps.
struct RecoveryPatch: Encodable {
    var recovery: RecoveryObservation
}

extension TrainStore {
    /// Additive, restartable import. Stable schedule IDs prevent retries overwriting edits.
    /// Returns how many sessions were added, or nil if it stopped on an error.
    @discardableResult
    func installWeeklyProgram() async -> Int? {
        do {
            var added = 0
            for day in WeeklyProgram.days {
                let id = WeeklyProgram.scheduleId(weekday: day.weekday)
                let existing: [ScheduleItem] = try await API.get("schedule_items", query: ["id": "eq.\(id)"])
                if !existing.isEmpty { continue }
                var plan: [PlanEntry] = []
                for item in day.exercises {
                    let category = [2, 4].contains(day.weekday) ? "upper" : "lower"
                    let ex = try await programExercise(item, category: category)
                    plan.append(PlanEntry(exerciseId: ex.id, sets: item.sets, reps: item.reps, maxReps: item.upper,
                                          quantityUnit: item.unit, programKey: item.key, notes: item.notes))
                }
                struct ImportRow: Encodable {
                    var id: String
                    var weekday: Int
                    var title: String
                    var exerciseIds: [String]
                    var plan: [PlanEntry]
                }
                let row = ImportRow(id: id, weekday: day.weekday, title: day.title, exerciseIds: plan.map(\.exerciseId), plan: plan)
                try await API.send("POST", "schedule_items", query: ["on_conflict": "id"], body: API.encoder.encode(row),
                                   prefer: "resolution=ignore-duplicates,return=minimal")
                added += 1
            }
            errorMessage = nil
            await load()
            return added
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func programExercise(_ item: ProgramExercise, category: String) async throws -> Exercise {
        for name in [item.name] + item.aliases {
            let matches: [Exercise] = try await API.get("exercises", query: ["name": "eq.\(name)"])
            if let match = matches.first { return match }
        }
        return try await API.insert("exercises", NewExercise(name: item.name, category: category, unit: "lb"), as: Exercise.self)
    }

    /// Empty observation for a program set. One-sided work starts on the left and alternates.
    nonisolated static func observation(for plan: PlanEntry?, index: Int) -> RecoveryObservation? {
        guard let plan, let exercise = WeeklyProgram.exercise(plan.programKey) else { return nil }
        return RecoveryObservation(side: exercise.perSide ? (index.isMultiple(of: 2) ? "L" : "R") : nil,
                                   programKey: plan.programKey, quantityUnit: plan.quantityUnit)
    }

    /// Details typed after a set was checked off are only in the draft, so write them before the draft goes away.
    func saveObservations() async throws {
        for set in blocks.flatMap(\.sets) where set.done {
            if let id = set.serverId, let recovery = set.recovery {
                try await API.patch("workout_sets", id: id, RecoveryPatch(recovery: recovery))
            }
        }
    }
}

extension TrainStore {
    /// Starts a scheduled item from another tab. Loads first, so a workout in progress is kept and a failed load starts nothing.
    func startScheduled(_ item: ScheduleItem) async {
        errorMessage = nil
        await load()
        guard errorMessage == nil else { return }
        await startSession(from: item)
    }
}
