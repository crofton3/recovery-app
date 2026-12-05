import Foundation

/// What the Watch asks for during a lift. Each call is safe to repeat, because the Watch can deliver a write twice.
extension TrainStore {
    /// False if anything failed to load, so the write is tried again later.
    private func loadForWatch() async -> Bool {
        errorMessage = nil
        await load()
        return errorMessage == nil
    }

    /// Opens today's workout, unless one is already open (started here, or by an earlier delivery).
    func startFromWatch(scheduleItemId: String) async -> Bool {
        guard await loadForWatch() else { return false }
        if session != nil { return true }
        // A plan deleted since the Watch got it still gets a workout, so its sets are kept and the queue moves on.
        await startSession(from: weekSchedule.first { $0.id == scheduleItemId })
        return session != nil
    }

    /// Records one set at its position within the exercise, adding the exercise or sets if the phone's plan has fewer.
    func logSetFromWatch(scheduleItemId: String, exerciseId: String, index: Int, weight: Double?, reps: Int?) async -> Bool {
        guard await startFromWatch(scheduleItemId: scheduleItemId) else { return false }
        if !blocks.contains(where: { $0.id == exerciseId }) {
            // A deleted exercise can never be saved, so drop the set rather than hold up everything behind it.
            guard let exercise = exercises.first(where: { $0.id == exerciseId }) else { return true }
            await addExercise(exercise)
        }
        guard let bi = blocks.firstIndex(where: { $0.id == exerciseId }) else { return false }
        while blocks[bi].sets.count <= index { addSet(to: exerciseId) }
        guard let bj = blocks.firstIndex(where: { $0.id == exerciseId }), blocks[bj].sets.indices.contains(index) else { return false }
        if blocks[bj].sets[index].done { return true }
        blocks[bj].sets[index].weight = Self.format(weight)
        blocks[bj].sets[index].reps = reps.map(String.init) ?? ""
        let setId = blocks[bj].sets[index].id
        await toggleDone(exerciseId: exerciseId, setId: setId)
        return blocks.first { $0.id == exerciseId }?.sets.first { $0.id == setId }?.done == true
    }

    /// Finishes the open workout. Nothing open means it was already finished.
    func finishFromWatch(scheduleItemId: String) async -> Bool {
        // After a relaunch the open workout has to be restored before it can be finished.
        if session == nil, !(await loadForWatch()) { return false }
        guard session != nil else { return true }
        await finish(writeToHealth: false)
        return session == nil
    }
}
