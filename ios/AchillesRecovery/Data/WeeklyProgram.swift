import Foundation

struct RecoveryObservation: Codable, Equatable {
    var side: String?
    var rir: Int?
    var rangeAndTechnique: String?
    var pain: Int?
    var nextMorningPain: Int?
    var qualityConfirmed: Bool?
    /// Saved with the set so history still knows what was logged after the schedule changes.
    var programKey: String?
    var quantityUnit: String?
}

struct ProgramExercise {
    var key: String
    var name: String
    var sets: Int
    var reps: Int
    var upper: Int?
    var unit = "reps"
    var notes = ""
    var rule = "Smallest increment after all sets reach the upper target."
    /// Logged as separate left and right sets.
    var perSide = false
    /// Names an existing exercise may already go by, so its history carries on.
    var aliases: [String] = []
}

struct ProgramDay {
    var weekday: Int
    var title: String
    var exercises: [ProgramExercise]
}

enum WeeklyProgram {
    static let guidance = """
        Week one: establish repeatable loads at about 2 RIR, not maximum lifts. Unknown weights stay blank. Record each side, range, technique, pain \
        and next-morning response. Allow about 48 hours between demanding lower sessions; count PT jumping and calf loading. Progress only one of \
        running, jumping or heavy calf loading at a time. No forced progression.
        """
    /// Personal figures are never written here; they live in `user_settings.program_notes`.
    static let baselines = """
        Record your own baselines in week one. Machine loads include starting resistance, so don't add it again. Establish heavy, endurance and \
        isometric calf loads separately, each at about 2 RIR.
        """
    static let safety = """
        No soreness: consider progression when appropriate. Warm-up soreness that disappears: maintain. Persistent warm-up soreness, or soreness \
        that disappears then returns: two days off and regress one level. Next-day tendon soreness: one day off, no progression. Increasing tendon \
        pain, swelling, stiffness or deteriorating heel height: reduce workload and consult PT. Machine loads, heel raises and hop proxies never \
        clear sprinting or sport. PT clearance is required for advanced jumps and explosive catches.
        """
    static let running = """
        Preset: walk 0.1 mi / jog 0.4 mi × 4, 2 mi total, jogging at 6 mph (10:00/mi). Optional longer stages: 0.1 mi walk with 0.5 / 0.75 / \
        1 mi jog intervals, truncated at 2 mi total. Keep the same pace while extending intervals. At least one rest day between runs; two during \
        the first two weeks; at most two stage advances per week. Completing a stage does not clear sprinting. Select changes manually with PT guidance.
        """
    static let days: [ProgramDay] = [
        .init(weekday: 1, title: "Lower A — Strength & tendon capacity", exercises: [
            .init(key: "sled-push-a", name: "Forward sled push", sets: 3, reps: 25, unit: "yards", rule: "Consistent speed and technique: distance OR load."),
            .init(key: "sled-pull-a", name: "Backward sled pull", sets: 3, reps: 25, unit: "yards", rule: "Consistent speed and technique: distance OR load."),
            .init(key: "calf-heavy", name: "Single-leg seated calf raise", sets: 4, reps: 6, upper: 8,
                notes: "Load includes starting resistance. Confirm about 2 RIR; rest 2–3 min.", rule: "All sets at 8, about 2 RIR: consider +5 lb.", perSide: true),
            .init(key: "standing-a", name: "Single-leg standing calf raise", sets: 3, reps: 8, upper: 12, notes: "Start bodyweight; full heel height; each leg.", perSide: true),
            .init(key: "tibialis", name: "Tibialis raise", sets: 3, reps: 15, upper: 25),
            .init(key: "split", name: "ATG split squat", sets: 3, reps: 3, upper: 5, notes: "Each leg; pause up to 5 sec. Elevate front foot if needed; comfortable ankle range.",
                rule: "Controlled depth and pause: range OR load.", perSide: true),
            .init(key: "rdl", name: "Romanian deadlift", sets: 3, reps: 6, upper: 8, rule: "All sets at 8, about 2 RIR: consider +5–10 lb."),
            .init(key: "quad", name: "Quad extension", sets: 3, reps: 10, upper: 15),
            .init(key: "abductor", name: "Hip abductor machine", sets: 3, reps: 12, upper: 20),
            .init(key: "nordic", name: "Assisted Nordic curl", sets: 2, reps: 5, upper: 8, rule: "Controlled lowering: reduce assistance."),
            .init(key: "iso-standing", name: "Standing calf isometric", sets: 3, reps: 30, unit: "seconds", notes: "Straight knee; maintain heel height.",
                rule: "20 → 30 → 45 sec, then resistance; return to 20–30 sec.")]),
        .init(weekday: 2, title: "Push + run", exercises: [
            .init(key: "incline", name: "Incline bench press", sets: 3, reps: 6, upper: 8, aliases: ["Incline bench"]),
            .init(key: "flat", name: "Flat supine press", sets: 3, reps: 8, upper: 12, aliases: ["Supine press"]),
            .init(key: "fly", name: "Chest fly", sets: 3, reps: 10, upper: 15),
            .init(key: "press", name: "Overhead press", sets: 3, reps: 6, upper: 10),
            .init(key: "dips", name: "Dips", sets: 3, reps: 8, upper: 12)]),
        .init(weekday: 3, title: "PT + optional kettlebells", exercises: [
            .init(key: "swing", name: "Kettlebell swing", sets: 3, reps: 10, aliases: ["KB swing"]),
            .init(key: "goblet", name: "Goblet squat", sets: 3, reps: 8, upper: 10),
            .init(key: "kb-row", name: "Single-arm kettlebell row", sets: 3, reps: 10, notes: "Each side.", perSide: true),
            .init(key: "getup", name: "Turkish get-up", sets: 2, reps: 2, notes: "Each side.", perSide: true),
            .init(key: "carry", name: "Suitcase carry", sets: 3, reps: 30, unit: "seconds",
                notes: "Each side. All kettlebells optional, RPE 6; PT takes priority. Skip lower-body work after heavy PT/jumping.", perSide: true)]),
        .init(weekday: 4, title: "Pull — Back, biceps & shoulders", exercises: [
            .init(key: "lat", name: "Lat pulldown", sets: 3, reps: 8, upper: 12),
            .init(key: "row", name: "Row of choice", sets: 3, reps: 8, upper: 12),
            .init(key: "rear", name: "Cable rear delt fly", sets: 3, reps: 12, upper: 15),
            .init(key: "lateral", name: "Lateral raise", sets: 3, reps: 12, upper: 20),
            .init(key: "preacher", name: "Preacher curl", sets: 3, reps: 8, upper: 12),
            .init(key: "curl-choice", name: "Bicep exercise of choice", sets: 3, reps: 10, upper: 12)]),
        .init(weekday: 5, title: "Lower B — Athletic performance", exercises: [
            .init(key: "sled-push-b", name: "Forward sled push", sets: 3, reps: 20, unit: "yards", rule: "Consistent speed and technique: distance OR load."),
            .init(key: "sled-pull-b", name: "Backward sled pull", sets: 3, reps: 25, unit: "yards", rule: "Consistent speed and technique: distance OR load."),
            .init(key: "jump", name: "Backward jump progression", sets: 2, reps: 3, upper: 5,
                notes: "Only one jump drill. 1: low-box drop and stable landing. 2: small backward jump, reset each rep. 3: box up, down, backward. PT assesses before reactive transitions.",
                rule: "PT clearance, stable landings, no adverse response: one variable only."),
            .init(key: "clean", name: "Hang clean technique / front squat", sets: 3, reps: 3,
                notes: "PVC/light bar, hip drive and front rack without aggressive jumping. Controlled front squat depth; eventually combine. Snatches later.",
                rule: "Consistent technique and PT clearance before explosive loaded catches; small load increase."),
            .init(key: "counter", name: "Counterbalance squat progression", sets: 3, reps: 5, upper: 10),
            .init(key: "calf-endurance", name: "Single-leg seated calf raise (endurance)", sets: 3, reps: 12, upper: 15, notes: "Establish separate endurance load, each leg.",
                rule: "All sets at 15, about 2 RIR: consider +5 lb.", perSide: true),
            .init(key: "standing-b", name: "Single-leg standing calf raise", sets: 3, reps: 12, upper: 15, notes: "Bodyweight, each leg; maintain heel height.", perSide: true),
            .init(key: "step", name: "Poliquin step-up", sets: 2, reps: 10, upper: 12, notes: "Each leg.", perSide: true),
            .init(key: "ham", name: "Hamstring curl", sets: 3, reps: 10, upper: 15),
            .init(key: "back", name: "Back extension", sets: 3, reps: 10, upper: 20, notes: "Later single-leg variation: 5–10 each side."),
            .init(key: "iso-seated", name: "Seated calf isometric", sets: 3, reps: 30, unit: "seconds", notes: "Bent knee; establish hold load independently of the dynamic load.",
                rule: "20 → 30 → 45 sec with heel height maintained, then resistance; return to 20–30 sec.")]),
        .init(weekday: 6, title: "Running progression", exercises: []),
        .init(weekday: 0, title: "Rest", exercises: [])]

    static func exercise(_ key: String?) -> ProgramExercise? {
        days.flatMap(\.exercises).first { $0.key == key }
    }

    /// Schedule row for each imported day. Stable, so repeat imports find it even after edits.
    static func scheduleId(weekday: Int) -> String { String(format: "ac111e50-0000-4000-8000-%012d", weekday) }

    enum DayKind { case workout, run, rest }

    /// What a scheduled item asks for. The program's Sunday and Saturday rows are rest and run days until exercises are added.
    static func kind(of item: ScheduleItem) -> DayKind {
        guard item.entries.isEmpty else { return .workout }
        if item.id == scheduleId(weekday: 0) { return .rest }
        if item.id == scheduleId(weekday: 6) { return .run }
        return .workout
    }

    /// The item the Today card acts on: a workout if one is due, otherwise a run, otherwise the rest day.
    static func dueItem(_ items: [ScheduleItem]) -> ScheduleItem? {
        items.first { kind(of: $0) == .workout } ?? items.first { kind(of: $0) == .run } ?? items.first
    }

    struct Logged {
        var done: Bool
        var reps: Int?
        var recovery: RecoveryObservation?
    }

    static func recommendation(plan: PlanEntry, sets: [Logged]) -> String {
        guard let exercise = exercise(plan.programKey) else { return "" }
        // Never treats completion or machine load as medical clearance.
        func ready(_ sets: [Logged]) -> Bool {
            sets.count >= plan.sets && sets.allSatisfy {
                $0.done && ($0.reps ?? 0) >= (plan.maxReps ?? plan.reps)
                && $0.recovery?.qualityConfirmed == true
                && ($0.recovery?.rir ?? -1) >= 2
                && $0.recovery?.pain == 0
                && $0.recovery?.nextMorningPain == 0
            }
        }
        // One-sided work needs the full set count on each side, so a strong side can't carry the other.
        let complete = exercise.perSide
            ? ["L", "R"].allSatisfy { side in ready(sets.filter { $0.recovery?.side == side }) }
            : ready(sets)
        return complete
            ? "After baseline week and symptom review, discuss: " + exercise.rule
            : "Maintain while establishing baseline or awaiting complete technique, RIR and next-morning review. " + exercise.rule
    }

    /// Short form of a set's quantity unit, such as "sec".
    static func unitLabel(_ unit: String?) -> String? {
        switch unit {
        case "seconds": "sec"
        case "yards": "yd"
        default: nil
        }
    }
}
