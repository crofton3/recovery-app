import SwiftUI

struct TodayView: View {
    @Environment(AppStore.self) private var store
    @State private var showSources = false
    var openTrain: (_ mode: Int) -> Void

    var body: some View {
        ZStack {
            Aurora.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 20) {
                    header
                    RecoveryCard()
                    HStack(alignment: .top, spacing: 20) {
                        NutritionCard()
                        WaterCard()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    DueTodayCard(openTrain: openTrain)
                    AchillesCheckCard()
                    if let message = store.errorMessage {
                        Text(message).font(.system(size: 13)).foregroundStyle(Aurora.alert)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable { await store.refresh() }
            .statusBarScrim()

            // Drawn over the scrim so the colour runs unbroken to the top of the screen.
            LinearGradient(colors: [Aurora.recovery, Aurora.strain, Aurora.sleep], startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(0.10)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                .frame(height: 240)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .foregroundStyle(Aurora.text)
        .task {
            await store.refresh()
            await store.syncSources(whoopDays: 3, healthDays: 7, quiet: true)
        }
        .onAppear { Task { await store.refresh() } }
        .sheet(isPresented: $showSources) { SourceSettingsSheet() }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
                Text("Today").font(.system(size: 28, weight: .bold))
            }
            Spacer()
            Button { showSources = true } label: {
                Image(systemName: "gearshape").font(.system(size: 18))
                    .frame(width: 44, height: 44)
                    .background(Aurora.card, in: Circle())
                    .overlay(Circle().stroke(Aurora.hairline, lineWidth: 1))
            }
            .accessibilityLabel("Recovery source and Apple Health")
        }
        .padding(.top, 8)
    }

    private var subtitle: String {
        let day = Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        if let week = store.weekPostOp { return "\(day) · Week \(week) post-op" }
        return day
    }
}

private struct NutritionCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(spacing: 12) {
            Text("Nutrition").caption().frame(maxWidth: .infinity, alignment: .leading)
            RingCluster(rings: [
                RingSpec(value: Double(store.calories) / Double(max(store.calorieTarget, 1)), color: Aurora.nutrition, label: "Calories", display: "\(store.calories) of \(store.calorieTarget)"),
                RingSpec(value: Double(store.protein) / Double(max(store.proteinTarget, 1)), color: Aurora.nutrition, label: "Protein", display: "\(store.protein) of \(store.proteinTarget) grams"),
            ], size: 124, stroke: 16, gap: 5) { EmptyView() }
            VStack(spacing: 6) {
                row("Calories", store.calories.formatted())
                row("Protein", "\(store.protein) g")
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .auroraCard()
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
            Spacer()
            Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit()
        }
    }
}

private struct WaterCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(spacing: 12) {
            Text("Water").caption().frame(maxWidth: .infinity, alignment: .leading)
            RingCluster(rings: [
                RingSpec(value: Double(store.waterOz) / Double(max(store.waterTarget, 1)), color: Aurora.water, label: "Water", display: "\(store.waterOz) of \(store.waterTarget) ounces"),
            ], size: 124, stroke: 16, gap: 5) {
                VStack(spacing: 0) {
                    Text("\(store.waterOz)").font(.system(size: 28, weight: .semibold)).monospacedDigit()
                    Text("of \(store.waterTarget) oz").font(.system(size: 12)).foregroundStyle(Aurora.textMuted)
                }
            }
            Button("+ 8 oz") { Task { await store.addWater(8) } }
                .buttonStyle(SecondaryButtonStyle())
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .auroraCard()
    }
}

private struct DueTodayCard: View {
    @Environment(AppStore.self) private var store
    @Environment(TrainStore.self) private var train
    @State private var starting = false
    var openTrain: (_ mode: Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Due today").caption()
            if store.schedule.isEmpty {
                Text("Nothing scheduled").font(.system(size: 22, weight: .semibold))
                Text("Build your weekly schedule on the Train tab.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
            } else {
                ForEach(store.schedule) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.system(size: 22, weight: .semibold))
                        if let t = item.reminderTime { Text("Reminder \(timeLabel(t))").font(.system(size: 15)).foregroundStyle(Aurora.textMuted) }
                    }
                }
                if let item = WeeklyProgram.dueItem(store.schedule) { action(for: item) }
            }
        }
        .auroraCard()
    }

    @ViewBuilder private func action(for item: ScheduleItem) -> some View {
        switch WeeklyProgram.kind(of: item) {
        case .rest:
            Text("Rest day. No lifting or running.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
        case .run:
            Text("Check soreness and rest days first.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
            Button("Open Run") { openTrain(TrainView.runMode) }
                .buttonStyle(PrimaryButtonStyle(tint: Aurora.strain))
        case .workout:
            Button("Start workout") {
                starting = true
                Task {
                    await train.startScheduled(item)
                    starting = false
                    openTrain(TrainView.sessionMode)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(starting)
        }
    }
}

private struct AchillesCheckCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Achilles check").caption()
                Spacer()
                Chip(text: store.achillesLogged ? "Logged today" : "Not logged today", tint: store.achillesLogged ? Aurora.recovery : Aurora.nutrition)
            }
            Text("Left Achilles").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
            stepper("Pain", value: $store.pain, tint: Aurora.alert)
            stepper("Swelling", value: $store.swelling, tint: Aurora.water)
            Button(store.achillesLogged ? "Update today's check" : "Log today's check") { Task { await store.saveAchilles() } }
                .buttonStyle(SecondaryButtonStyle())
        }
        .auroraCard()
    }

    private func stepper(_ label: String, value: Binding<Int>, tint: Color) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.system(size: 17, weight: .semibold))
                Text("0 none, 10 worst").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
            }
            Spacer()
            HStack(spacing: 12) {
                roundButton("minus", label: "Lower \(label.lowercased())") { value.wrappedValue = max(0, value.wrappedValue - 1) }
                Text("\(value.wrappedValue)").font(.system(size: 28, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(tint).frame(minWidth: 40)
                roundButton("plus", label: "Raise \(label.lowercased())") { value.wrappedValue = min(10, value.wrappedValue + 1) }
            }
        }
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .bold))
                .frame(width: 44, height: 44)
                .background(Aurora.cardRaised, in: Circle())
                .overlay(Circle().stroke(Aurora.borderControl, lineWidth: 1))
        }
        .accessibilityLabel(label)
    }
}
