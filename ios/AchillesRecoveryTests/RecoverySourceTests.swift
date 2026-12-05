import Foundation
import Testing
@testable import AchillesRecovery

struct RecoverySourceTests {
    private func whoop(_ date: String, _ score: Double?) -> RecoveryDaily {
        RecoveryDaily(whoop: WhoopDaily(date: date, recoveryScore: score, hrv: 70, strain: 11))
    }

    private func health(_ date: String, _ score: Double?) -> RecoveryDaily {
        RecoveryDaily(health: HealthDaily(date: date, readiness: score, hrvSdnn: 45, sleepHours: 6, sleepNeedHours: 8, load: 7))
    }

    @Test func autoPicksWhoopWhenItHasAScoreAndHealthOtherwise() {
        let rows = [health("2026-03-03", 52), whoop("2026-03-01", 80), health("2026-03-01", 40),
                    whoop("2026-03-02", nil), health("2026-03-02", 61), whoop("2026-03-04", nil)]
        let days = RecoveryDaily.resolve(rows, source: .auto)
        #expect(days.map(\.date) == ["2026-03-01", "2026-03-02", "2026-03-03", "2026-03-04"])
        #expect(days.map(\.source) == [.whoop, .appleHealth, .appleHealth, .whoop])
        #expect(days.map(\.score) == [80, 61, 52, nil])
    }

    @Test func aFixedSourceNeverShowsTheOther() {
        let rows = [whoop("2026-03-01", 80), health("2026-03-01", 40), health("2026-03-02", 61)]
        #expect(RecoveryDaily.resolve(rows, source: .whoop).map(\.score) == [80])
        #expect(RecoveryDaily.resolve(rows, source: .appleHealth).map(\.score) == [40, 61])
    }

    @Test func hrvMeasuresStayApartAndNamesFollowTheSource() {
        let w = whoop("2026-03-01", 80), h = health("2026-03-01", 40)
        #expect(w.hrvRmssd == 70 && w.hrvSdnn == nil && w.hrv == 70)
        #expect(h.hrvSdnn == 45 && h.hrvRmssd == nil && h.hrv == 45)
        #expect(h.sleepPerformance == 75)
        #expect(w.source.scoreName == "Recovery" && h.source.scoreName == "Readiness")
        #expect(w.source.loadName == "Strain" && h.source.loadName == "Load")
    }

    @Test func settingValuesMatchTheDatabase() {
        #expect(RecoverySource.allCases.map(\.rawValue) == ["whoop", "apple_health", "auto"])
    }

    @Test func rowsFromTheViewDecode() throws {
        let json = #"[{"date":"2026-03-01","source":"apple_health","score":55,"load":9,"hrv_sdnn":45,"hrv_rmssd":null,"baseline_nights":12}]"#
        let rows = try API.decoder.decode([RecoveryDaily].self, from: Data(json.utf8))
        #expect(rows.first?.source == .appleHealth)
        #expect(rows.first?.hrv == 45 && rows.first?.baselineNights == 12)
    }

    @Test func rehabPhasesAreTrimmedToTheChart() throws {
        let surgery = try #require(Day.parse("2026-01-01"))
        let range = surgery.addingTimeInterval(21 * 86_400)...surgery.addingTimeInterval(56 * 86_400)
        let spans = PhaseSpan.spans(surgeryDate: "2026-01-01", in: range)
        #expect(spans.map(\.number) == [2, 3])
        #expect(spans.first?.start == range.lowerBound && spans.last?.end == range.upperBound)
        #expect(PhaseSpan.spans(surgeryDate: nil, in: range).isEmpty)
    }
}
