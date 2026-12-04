import SwiftUI

private let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

struct ScheduleEditorView: View {
    @Environment(TrainStore.self) private var train
    @State private var target: EditTarget?

    struct EditTarget: Identifiable {
        let id = UUID()
        var weekday: Int
        var item: ScheduleItem?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WeeklyProgramCard()
            VStack(alignment: .leading, spacing: 2) {
                Text("Weekly schedule").font(.system(size: 22, weight: .semibold))
                Text("Reminders arrive at the time you set.").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
            }
            ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { weekday in
                dayCard(weekday)
            }
        }
        .sheet(item: $target) { t in
            ScheduleItemSheet(weekday: t.weekday, item: t.item)
        }
    }

    private func summary(_ item: ScheduleItem) -> String {
        let parts = item.entries.map { e -> String in
            let name = train.exercises.first(where: { $0.id == e.exerciseId })?.name ?? "Exercise"
            return e.plan.map { "\(name) \($0.summary)" } ?? name
        }
        return parts.isEmpty ? "No exercises yet" : parts.joined(separator: " · ")
    }

    private func dayCard(_ weekday: Int) -> some View {
        let items = train.weekSchedule.filter { $0.weekday == weekday }
        let isToday = weekday == Day.weekday
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(dayNames[weekday]).caption().foregroundStyle(isToday ? Aurora.recovery : Aurora.textMuted)
                Spacer()
                Button { target = EditTarget(weekday: weekday, item: nil) } label: {
                    Image(systemName: "plus").font(.system(size: 15, weight: .bold)).foregroundStyle(Aurora.strain)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .padding(.vertical, -8)
                .accessibilityLabel("Add session on \(dayNames[weekday])")
            }
            .frame(minHeight: 28)
            if items.isEmpty {
                Text("Rest").font(.system(size: 17)).foregroundStyle(Aurora.textMuted)
            }
            ForEach(items) { item in
                Button { target = EditTarget(weekday: weekday, item: item) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Aurora.text).multilineTextAlignment(.leading)
                            Text(summary(item)).font(.system(size: 13)).foregroundStyle(Aurora.textMuted).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Text(item.reminderTime.map { timeLabel($0) } ?? "No reminder")
                            .font(.system(size: 15)).foregroundStyle(item.reminderTime == nil ? Aurora.textMuted : Aurora.text)
                            .padding(.horizontal, 10).frame(minHeight: 36)
                            .background(Aurora.cardRaised, in: RoundedRectangle(cornerRadius: Aurora.radiusSm, style: .continuous))
                    }
                    .frame(minHeight: 44)
                }
            }
        }
        .auroraCard()
        .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLg, style: .continuous).stroke(isToday ? Aurora.recovery.opacity(0.5) : .clear, lineWidth: 1))
    }
}

func timeLabel(_ hhmmss: String) -> String {
    let parts = hhmmss.split(separator: ":")
    guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return hhmmss }
    var comps = DateComponents(); comps.hour = h; comps.minute = m
    guard let d = Calendar.current.date(from: comps) else { return hhmmss }
    return d.formatted(date: .omitted, time: .shortened)
}

struct ScheduleItemSheet: View {
    /// Newer iOS draws steppers taller than a line of text, so stacked ones collide without a set row height.
    private let stepperRow: CGFloat = 44

    @Environment(TrainStore.self) private var train
    @Environment(\.dismiss) private var dismiss

    var weekday: Int
    var item: ScheduleItem?

    @State private var title = ""
    @State private var selectedDay = 1
    @State private var remind = true
    @State private var time = Calendar.current.date(from: DateComponents(hour: 18, minute: 30)) ?? Date()
    @State private var plan: [PlanEntry] = []
    @State private var choosing = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Session") {
                    Picker("Day", selection: $selectedDay) {
                        ForEach(0..<7) { Text(dayNames[$0]).tag($0) }
                    }
                    TextField("Title, for example Lower body", text: $title)
                    Toggle("Remind me", isOn: $remind)
                    if remind { DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute) }
                }
                Section {
                    ForEach($plan, id: \.exerciseId) { $entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(train.exercises.first(where: { $0.id == entry.exerciseId })?.name ?? "Unknown exercise")
                                .font(.headline)
                            Stepper("Sets: \(entry.sets)", value: $entry.sets, in: 1...10)
                                .frame(minHeight: stepperRow)
                            Stepper("Target (\(entry.quantityUnit ?? "reps")): \(entry.reps)", value: $entry.reps, in: 1...300)
                                .frame(minHeight: stepperRow)
                                .onChange(of: entry.reps) { _, reps in
                                    if let upper = entry.maxReps, upper < reps { entry.maxReps = reps }
                                }
                            if entry.maxReps != nil {
                                Stepper("Upper target: \(entry.maxReps ?? entry.reps)", value: Binding(
                                    get: { max(entry.maxReps ?? entry.reps, entry.reps) }, set: { entry.maxReps = $0 }), in: entry.reps...300)
                                    .frame(minHeight: stepperRow)
                            }
                            if let notes = entry.notes, !notes.isEmpty { Text(notes).font(.footnote) }
                        }
                        .padding(.vertical, 4)
                    }
                    .onDelete { plan.remove(atOffsets: $0) }
                    .onMove { plan.move(fromOffsets: $0, toOffset: $1) }
                    Button("Choose exercises") { choosing = true }
                } header: {
                    HStack {
                        Text("Exercises, in order")
                        Spacer()
                        EditButton().textCase(nil)
                    }
                } footer: {
                    Text("Swipe left to remove, or tap Edit to reorder. Sets and reps are your targets. Weights come from your last session.")
                }
                if let item {
                    Section {
                        Button("Delete session", role: .destructive) {
                            Task { await train.deleteScheduleItem(item.id); dismiss() }
                        }
                        .foregroundStyle(Aurora.alert)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Aurora.bg)
            .navigationTitle(dayNames[weekday])
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $choosing) {
                NavigationStack {
                    ExerciseList(selected: Set(plan.map(\.exerciseId))) { ex in
                        if let i = plan.firstIndex(where: { $0.exerciseId == ex.id }) { plan.remove(at: i) }
                        else { plan.append(PlanEntry(exerciseId: ex.id, sets: 3, reps: 10)) }
                    }
                    .navigationTitle("Choose exercises")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { choosing = false } } }
                }
                .preferredColorScheme(.dark)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            selectedDay = weekday
            guard let item else { return }
            title = item.title
            plan = item.entries.map { $0.plan ?? PlanEntry(exerciseId: $0.exerciseId, sets: 3, reps: 10) }
            if let t = item.reminderTime {
                let p = t.split(separator: ":")
                if p.count >= 2, let h = Int(p[0]), let m = Int(p[1]) {
                    time = Calendar.current.date(from: DateComponents(hour: h, minute: m)) ?? time
                }
            } else { remind = false }
        }
    }

    private func save() {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        let reminder = remind ? String(format: "%02d:%02d:00", c.hour ?? 18, c.minute ?? 30) : nil
        Task {
            await train.saveScheduleItem(id: item?.id, weekday: selectedDay, title: title.trimmingCharacters(in: .whitespaces), plan: plan, reminderTime: reminder)
            dismiss()
        }
    }
}
