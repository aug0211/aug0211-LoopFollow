// LoopFollow
// AlarmTitle.swift

import Foundation

/// Fork: an alert is titled with the name its alarm was given ("Stuck High BG Alert"), so two
/// alarms of one type read apart. An alarm still named for its type keeps the type's title, and
/// its phase title ("Override Ending Soon"). A renamed alarm's phase title leads its body.
/// LF Hub does the same (Engine/Alarms/AlarmTitle.Fork.cs).
enum AlarmTitle {
    /// The name, when it is the alarm's own and not its type's.
    static func ownName(_ alarm: Alarm) -> String? {
        let name = alarm.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == alarm.type.rawValue ? nil : name
    }

    /// The alert's title.
    static func title(_ alarm: Alarm, phase: String?) -> String {
        ownName(alarm) ?? phase ?? alarm.type.rawValue
    }

    /// The alert's body: a renamed alarm's phase title first, on its own line.
    static func body(_ alarm: Alarm, phase: String?, _ body: String?) -> String? {
        guard ownName(alarm) != nil, let phase else { return body }
        guard let body, !body.isEmpty else { return phase }
        return phase + "\n" + body
    }
}
