import SwiftUI

struct WeeklyProgramCard: View {
    @Environment(TrainStore.self) private var train
    @Environment(AppStore.self) private var app
    @State private var importing = false
    @State private var expanded = false
    @State private var reviewing = false
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Weekly Achilles program").font(.headline)
            Text("Baseline week first · all changes are manual").font(.subheadline)
            DisclosureGroup("Plan, baselines and progression rules", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    if let notes = app.settings.programNotes, !notes.isEmpty {
                        Text("Your progression plan").font(.subheadline.bold())
                        Text(notes)
                        Divider()
                    }
                    Text(WeeklyProgram.guidance)
                    Text(WeeklyProgram.baselines)
                    Text("Rest 2–3 minutes for heavy compounds and calf work; 60–90 seconds for accessories. Reduce some accessories to two sets if recovery requires it.")
                    Text("Wednesday: PT first. Kettlebells optional at RPE 6. High-force calf isometrics only with PT, as directed, 3–5 sec.")
                    Text(WeeklyProgram.running)
                    Text(WeeklyProgram.safety)
                    Text("Set targets with your clinician. Machine loads cannot measure peak force. Sprinting and unrestricted sport require clinician clearance.")
                }.font(.footnote)
            }
            Button(importing ? "Adding program…" : "Add weekly program to schedule") {
                importing = true
                result = nil
                Task {
                    if let added = await train.installWeeklyProgram() {
                        result = added == 0 ? "Every program session is already in your schedule." : "Added \(added) of \(WeeklyProgram.days.count) sessions."
                    } else {
                        result = train.errorMessage.map { "Stopped: \($0) Tap again to finish." }
                    }
                    importing = false
                }
            }
            .buttonStyle(PrimaryButtonStyle(tint: Aurora.strain))
            .disabled(importing)
            if let result { Text(result).font(.footnote).foregroundStyle(Aurora.recovery) }
            Button("Review symptoms and baselines") { reviewing = true }
                .buttonStyle(SecondaryButtonStyle())
            Text("Adds missing program sessions; preserves existing sessions and your edits. Tuesday and Saturday runs use the Run tab. Sunday is rest. Move days and edit targets in the schedule.")
                .font(.footnote).foregroundStyle(Aurora.textMuted)
        }.auroraCard()
        .sheet(isPresented: $reviewing) { ProgramReviewSheet() }
    }
}

struct RecoveryFields: View {
    @Binding var observation: RecoveryObservation?

    /// A picker's "not chosen" tag is stored as nothing, so it can never count as a recorded value.
    private func value<T: Equatable>(_ path: WritableKeyPath<RecoveryObservation, T?>, empty: T) -> Binding<T> {
        Binding(get: { observation?[keyPath: path] ?? empty }, set: {
            var item = observation ?? RecoveryObservation()
            item[keyPath: path] = $0 == empty ? nil : $0
            observation = item
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            labelled("Side") {
                Picker("Side", selection: value(\.side, empty: "")) {
                    Text("Choose side").tag("")
                    Text("Left").tag("L")
                    Text("Right").tag("R")
                    Text("Bilateral").tag("both")
                }
            }
            number("RIR", path: \.rir)
            number("Pain during (0–10)", path: \.pain)
            number("Next-morning tendon pain (0–10)", path: \.nextMorningPain)
            TextField("Range, heel height, technique / assistance", text: value(\.rangeAndTechnique, empty: ""), axis: .vertical)
            Toggle("Target height / technique maintained", isOn: Binding(
                get: { observation?.qualityConfirmed == true },
                set: {
                    var item = observation ?? RecoveryObservation()
                    item.qualityConfirmed = $0
                    observation = item
                }))
        }
        .font(.subheadline)
    }

    /// Menu pickers outside a form hide their title, so show it alongside.
    private func labelled(_ title: String, @ViewBuilder picker: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            picker().labelsHidden().pickerStyle(.menu)
        }
    }

    private func number(_ title: String, path: WritableKeyPath<RecoveryObservation, Int?>) -> some View {
        labelled(title) {
            Picker(title, selection: value(path, empty: -1)) {
                Text("Not recorded").tag(-1)
                ForEach(0...10, id: \.self) { Text(String($0)).tag($0) }
            }
        }
    }
}

/// Reuses saved sets so the next-morning review remains available after Finish.
struct ProgramReviewSheet: View {
    @Environment(TrainStore.self) private var train
    @Environment(\.dismiss) private var dismiss
    @State private var sets: [WorkoutSet] = []
    @State private var status: [String: String] = [:]
    @State private var message: String?
    @State private var loaded = false

    /// One exercise in one workout.
    private struct ReviewGroup: Identifiable {
        var id: String
        var exerciseId: String
        var programKey: String
        var date: String
        var setIds: [String]
    }

    private var groups: [ReviewGroup] {
        var out: [ReviewGroup] = []
        for set in sets {
            guard let key = set.recovery?.programKey else { continue }
            let id = set.sessionId + key
            if let index = out.firstIndex(where: { $0.id == id }) {
                out[index].setIds.append(set.id)
            } else {
                let date = TrainStore.date(set.createdAt).map { $0.formatted(.dateTime.weekday().month().day()) } ?? ""
                out.append(ReviewGroup(id: id, exerciseId: set.exerciseId, programKey: key, date: date, setIds: [set.id]))
            }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            List {
                Text("Review recorded sets after your workout. Left and right can have different symptoms. Save each edited set.").font(.footnote)
                if let message { Text(message).foregroundStyle(Aurora.alert) }
                if loaded && sets.isEmpty && message == nil { Text("No finished program sets yet.") }
                ForEach(groups) { group in
                    Section("\(train.exercises.first { $0.id == group.exerciseId }?.name ?? "Exercise") · \(group.date)") {
                        ForEach($sets) { $set in
                            if group.setIds.contains(set.id) { row($set) }
                        }
                        Text(advice(group)).font(.footnote).foregroundStyle(Aurora.textMuted)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Baseline & morning review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task { await load() }
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ set: Binding<WorkoutSet>) -> some View {
        let value = set.wrappedValue
        let unit = train.exercises.first { $0.id == value.exerciseId }?.unit ?? "lb"
        return DisclosureGroup("Set \(value.setNo) · \(WorkoutFormat.set(value, unit: unit))") {
            RecoveryFields(observation: set.recovery)
            Button("Save review") { save(value) }.buttonStyle(.borderless)
            if let text = status[value.id] { Text(text).font(.caption) }
        }
    }

    private func advice(_ group: ReviewGroup) -> String {
        let entry = train.weekSchedule.flatMap { $0.plan ?? [] }.first { $0.programKey == group.programKey }
        let fallback = WeeklyProgram.exercise(group.programKey).map {
            PlanEntry(exerciseId: group.exerciseId, sets: $0.sets, reps: $0.reps, maxReps: $0.upper, quantityUnit: $0.unit, programKey: $0.key)
        }
        guard let plan = entry ?? fallback else { return "" }
        let logged = sets.filter { group.setIds.contains($0.id) }.map { WeeklyProgram.Logged(done: $0.done, reps: $0.reps, recovery: $0.recovery) }
        return WeeklyProgram.recommendation(plan: plan, sets: logged)
    }

    private func save(_ set: WorkoutSet) {
        guard let recovery = set.recovery else { return }
        status[set.id] = "Saving…"
        Task {
            do {
                try await API.patch("workout_sets", id: set.id, RecoveryPatch(recovery: recovery))
                status[set.id] = "Saved."
            } catch { status[set.id] = error.localizedDescription }
        }
    }

    private func load() async {
        do {
            var query = ["recovery": "not.is.null", "done": "eq.true", "order": "created_at.desc", "limit": "200"]
            // The workout in progress is edited on the Session screen; finishing it would overwrite a review made here.
            if let active = train.session { query["session_id"] = "neq.\(active.id)" }
            sets = try await API.get("workout_sets", query: query)
        } catch { message = error.localizedDescription }
        loaded = true
    }
}
