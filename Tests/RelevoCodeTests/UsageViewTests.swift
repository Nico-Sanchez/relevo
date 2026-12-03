import Foundation
import Testing
@testable import RelevoCode
@testable import RelevoCodeApp

@MainActor
@Suite struct UsageViewTests {
    let now = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: .now)!

    func window(_ utilization: Double, resetsIn interval: TimeInterval?) -> UsageWindow {
        UsageWindow(id: "five_hour", utilization: utilization, resetsAt: interval.map { now.addingTimeInterval($0) })
    }

    @Test func saysWhenAFullWindowResetsLaterToday() {
        let reset = now.addingTimeInterval(2 * 3600)
        #expect(UsageView.limitEnd(of: window(100, resetsIn: 2 * 3600), now: now) == "until \(reset.formatted(date: .omitted, time: .shortened))")
        #expect(UsageView.limitEnd(of: window(104, resetsIn: 2 * 3600), now: now) != nil)
    }

    @Test func namesTheDayWhenTheResetIsAnotherDay() {
        let reset = now.addingTimeInterval(3 * 86400)
        #expect(UsageView.limitEnd(of: window(100, resetsIn: 3 * 86400), now: now) == "until \(reset.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
    }

    @Test func saysNothingBelowTheLimitOrWithoutAFutureReset() {
        #expect(UsageView.limitEnd(of: window(99, resetsIn: 3600), now: now) == nil)
        #expect(UsageView.limitEnd(of: window(100, resetsIn: nil), now: now) == nil)
        #expect(UsageView.limitEnd(of: window(100, resetsIn: -60), now: now) == nil)
    }
}
