import SwiftUI

struct TrainView: View {
    @Environment(TrainStore.self) private var train
    static let sessionMode = 0
    static let runMode = 2
    @Binding var mode: Int
    @State private var showPicker = false
    @State private var openDay: CalendarDay?

    var body: some View {
        NavigationStack {
            ZStack {
                Aurora.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 20) {
                        header
                        Picker("View", selection: $mode) {
                            Text("Session").tag(0)
                            Text("Run").tag(Self.runMode)
                            Text("Schedule").tag(1)
                        }
                        .pickerStyle(.segmented)

                        switch mode {
                        case 0: sessionContent
                        case Self.runMode: RunSection()
                        default: ScheduleEditorView()
                        }

                        if let message = train.errorMessage {
                            Text(message).font(.system(size: 13)).foregroundStyle(Aurora.alert)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .statusBarScrim()
            }
            .foregroundStyle(Aurora.text)
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                }
            }
            .sheet(isPresented: $showPicker) {
                ExercisePickerSheet { ex in Task { await train.addExercise(ex) } }
            }
            .sheet(item: $openDay) { WorkoutDaySheet(day: $0.id) }
        }
        .task { await train.load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
            Text("Train").font(.system(size: 28, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    @ViewBuilder private var sessionContent: some View {
        if let session = train.session {
            SessionSummary(session: session)
            ForEach(train.blocks) { block in
                ExerciseCard(exerciseId: block.id)
            }
            Button("+ Add exercise") { showPicker = true }
                .buttonStyle(SecondaryButtonStyle())
            Button("Finish workout") { Task { await train.finish() } }
                .buttonStyle(PrimaryButtonStyle())
        } else {
            if let notice = train.savedNotice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Aurora.recovery)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .auroraCard()
            }
            StartCard(openRun: { mode = Self.runMode })
            WorkoutCalendarCard(onOpen: { openDay = $0 })
        }
    }
}

private struct StartCard: View {
    @Environment(TrainStore.self) private var train
    var openRun: () -> Void

    var body: some View {
        let today = train.weekSchedule.filter { $0.weekday == Day.weekday }
        VStack(alignment: .leading, spacing: 12) {
            Text("Due today").caption()
            if today.isEmpty {
                Text("Nothing scheduled").font(.system(size: 22, weight: .semibold))
                Text("Add sessions in Schedule, or start a quick one.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
            }
            ForEach(today) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).font(.system(size: 22, weight: .semibold))
                    if WeeklyProgram.kind(of: item) == .rest {
                        Text("Rest day. No lifting or running.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                    } else if WeeklyProgram.kind(of: item) == .run {
                        Text("Check soreness and rest days first.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                        Button("Open Run", action: openRun).buttonStyle(PrimaryButtonStyle(tint: Aurora.strain))
                    } else {
                        Text("\(item.exerciseIds?.count ?? 0) exercises").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                        Button("Start workout") { Task { await train.startSession(from: item) } }
                            .buttonStyle(PrimaryButtonStyle())
                        if item.id == WeeklyProgram.scheduleId(weekday: 2) {
                            Button("Open Run for after lifting", action: openRun).buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }
            }
            Button("Quick session") { Task { await train.startSession(from: nil) } }
                .buttonStyle(SecondaryButtonStyle())
        }
        .auroraCard()
    }
}

private struct SessionSummary: View {
    @Environment(TrainStore.self) private var train
    var session: WorkoutSession

    var body: some View {
        let done = train.blocks.reduce(0) { $0 + $1.sets.filter(\.done).count }
        let prs = train.blocks.reduce(0) { $0 + $1.sets.filter(\.isPR).count }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title).font(.system(size: 22, weight: .semibold))
                    if let started = session.startedAt, let d = ISO8601DateFormatter().date(from: started) {
                        Text("Started \(d.formatted(date: .omitted, time: .shortened))").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                    }
                }
                Spacer()
                if let started = session.startedAt, let d = ISO8601DateFormatter().date(from: started) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(timerInterval: d...Date.distantFuture, countsDown: false)
                            .font(.system(size: 28, weight: .semibold)).monospacedDigit().foregroundStyle(Aurora.strain)
                        Text("elapsed").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
                    }
                }
            }
            HStack(spacing: 8) {
                Chip(text: done == 1 ? "1 set done" : "\(done) sets done", tint: Aurora.recovery)
                if prs > 0 { Chip(text: "\(prs) PR", tint: Aurora.nutrition) }
            }
        }
        .auroraCard()
    }
}

private struct ExerciseCard: View {
    @Environment(TrainStore.self) private var train
    var exerciseId: String
    @State private var confirmRemove = false

    var body: some View {
        @Bindable var train = train
        if let bi = train.blocks.firstIndex(where: { $0.id == exerciseId }) {
            let block = train.blocks[bi]
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(block.exercise.name).font(.system(size: 17, weight: .semibold))
                        if let p = block.plan {
                            Text("Plan: \(p.summary)").font(.system(size: 13)).foregroundStyle(Aurora.strain)
                        }
                        if block.priorBest > 0 {
                            Text("Beat your best to earn a PR").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
                        } else {
                            Text("First time logging this").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
                        }
                    }
                    Spacer()
                    Chip(text: block.exercise.category.capitalized, tint: block.exercise.category == "rehab" ? Aurora.alert : Aurora.strain)
                    Menu {
                        Button("Remove from workout", systemImage: "trash", role: .destructive) {
                            if block.sets.contains(where: \.done) {
                                confirmRemove = true
                            } else {
                                Task { await train.removeExercise(exerciseId) }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Aurora.textMuted)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Options for \(block.exercise.name)")
                }
                .confirmationDialog("Remove \(block.exercise.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
                    Button("Remove and delete logged sets", role: .destructive) {
                        Task { await train.removeExercise(exerciseId) }
                    }
                } message: {
                    Text("Sets you've already marked done for this exercise will be deleted.")
                }
                if let plan = block.plan, plan.programKey != nil {
                    if let notes = plan.notes, !notes.isEmpty { Text(notes).font(.footnote) }
                    let logged = block.sets.map { WeeklyProgram.Logged(done: $0.done, reps: Int($0.reps), recovery: $0.recovery) }
                    Text(WeeklyProgram.recommendation(plan: plan, sets: logged)).font(.footnote).foregroundStyle(Aurora.textMuted)
                }
                VStack(spacing: 8) {
                    ForEach(Array(block.sets.enumerated()), id: \.element.id) { si, set in
                        SetRowView(draft: train.binding(exerciseId: exerciseId, setId: set.id, fallback: set), number: si + 1, unit: block.exercise.unit,
                                   quantityUnit: block.plan?.quantityUnit, tracksRecovery: block.plan?.programKey != nil) {
                            Task { await train.toggleDone(exerciseId: exerciseId, setId: set.id) }
                        }
                    }
                }
                Button("+ Add set") { train.addSet(to: exerciseId) }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Aurora.strain)
                    .frame(minHeight: 44)
            }
            .auroraCard()
        }
    }
}

struct SetRowView: View {
    @Binding var draft: TrainStore.SetDraft
    var number: Int
    var unit: String
    var quantityUnit: String?
    var tracksRecovery = false
    var onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row
            if tracksRecovery {
                DisclosureGroup("Baseline & symptom details") { RecoveryFields(observation: $draft.recovery) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(minHeight: 76)
        .background(draft.done ? Aurora.recovery.opacity(0.14) : Aurora.cardRaised, in: RoundedRectangle(cornerRadius: Aurora.radiusMd, style: .continuous))
        .animation(Aurora.fast, value: draft.done)
        .animation(Aurora.base, value: draft.isPR)
    }

    private var row: some View {
        HStack(spacing: 8) {
            VStack(spacing: 0) {
                Text("\(number)").font(.system(size: 17, weight: .semibold))
                if let side = draft.recovery?.side, side == "L" || side == "R" { Text(side).font(.system(size: 12, weight: .bold)) }
            }
            .foregroundStyle(Aurora.textMuted).frame(width: 22)
            field($draft.weight, caption: draft.lastWeight.map { "was \(TrainStore.format($0)) \(unit)" } ?? unit, keyboard: .decimalPad, label: "Weight for set \(number)")
            field($draft.reps, caption: draft.lastReps.map { "was \($0)" } ?? (quantityUnit ?? "reps"), keyboard: .numberPad, label: "\((quantityUnit ?? "reps").capitalized) for set \(number)")
            // The slot is always there, so the fields line up whether or not a set is a record.
            ZStack {
                if draft.isPR {
                    Text("PR").font(.system(size: 12, weight: .bold)).tracking(0.7)
                        .foregroundStyle(Aurora.nutrition)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Aurora.nutrition.opacity(0.14), in: Capsule())
                        .fixedSize()
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .frame(width: 32)
            Button(action: onToggle) {
                Image(systemName: "checkmark").font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(draft.done ? Aurora.onAccent : Color.clear)
                    .frame(width: 44, height: 44)
                    .background(draft.done ? Aurora.recovery : Color.clear, in: Circle())
                    .overlay(Circle().stroke(draft.done ? Aurora.recovery : Aurora.borderControl, lineWidth: 1.5))
                    .shadow(color: draft.done ? Aurora.recovery.opacity(0.35) : .clear, radius: 8)
            }
            .accessibilityLabel(draft.done ? "Mark set \(number) not done" : "Mark set \(number) done")
        }
    }

    private func field(_ text: Binding<String>, caption: String, keyboard: UIKeyboardType, label: String) -> some View {
        VStack(spacing: 2) {
            TextField("", text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.center)
                .font(.system(size: 24, weight: .semibold)).monospacedDigit()
                .frame(height: 40)
                .background(Aurora.card, in: RoundedRectangle(cornerRadius: Aurora.radiusSm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Aurora.radiusSm, style: .continuous).stroke(Aurora.borderControl, lineWidth: 1))
                .accessibilityLabel(label)
            Text(caption).font(.system(size: 12)).foregroundStyle(Aurora.textMuted).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}
