// LoopFollow
// AlarmTitleTests.swift

import Foundation
@testable import LoopFollow
import Testing

/// An alert carries the name its alarm was given (AlarmTitle), the same cases as LF Hub's
/// AlarmTitleTests, so the app and the hub title an alert alike.
struct AlarmTitleTests {
    private func alarm(_ type: AlarmType, named name: String? = nil) -> Alarm {
        var a = Alarm(type: type)
        if let name { a.name = name }
        return a
    }

    @Test func renamedAlarmIsTitledWithItsName() {
        let stuck = alarm(.high, named: " Stuck High BG Alert ")
        #expect(AlarmTitle.title(stuck, phase: nil) == "Stuck High BG Alert")
        #expect(AlarmTitle.body(stuck, phase: nil, nil) == nil)
    }

    @Test func alarmNamedForItsTypeKeepsTheTypeTitle() {
        #expect(AlarmTitle.title(alarm(.high), phase: nil) == "High BG Alert")
        #expect(AlarmTitle.title(alarm(.high, named: "  "), phase: nil) == "High BG Alert")
        #expect(AlarmTitle.title(alarm(.overrideEnd), phase: "Override Ending Soon") == "Override Ending Soon")
        #expect(AlarmTitle.body(alarm(.overrideEnd), phase: "Override Ending Soon", nil) == nil)
    }

    @Test func renamedAlarmsPhaseTitleLeadsTheBody() {
        let named = alarm(.overrideEnd, named: "Exercise override")
        #expect(AlarmTitle.title(named, phase: "Override Ending Soon") == "Exercise override")
        #expect(AlarmTitle.body(named, phase: "Override Ending Soon", nil) == "Override Ending Soon")
        #expect(AlarmTitle.body(named, phase: "Soon", "Rest") == "Soon\nRest")
        #expect(AlarmTitle.body(named, phase: nil, "Rest") == "Rest")
    }
}
