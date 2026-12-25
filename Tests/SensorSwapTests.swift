// LoopFollow
// SensorSwapTests.swift

import Foundation
@testable import LoopFollow
import Testing

/// Remote sensor swap for Trio (Dexcom G6 with two transmitters): the command as Trio reads it, the
/// sensors in its devicestatus and in its reply, when the swap is offered, what the screen says and
/// offers, and a command's way from the send to its result.
@MainActor
struct SensorSwapTests {
    /// This moment, to the second: a reply is timed by the clock, and a devicestatus is compared with it.
    private let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))

    private func json(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    // MARK: The command

    @Test("swap_sensor names the transmitter to end up on and carries its own command id")
    func commandPayload() throws {
        let payload = PushNotificationManager.sensorSwapPayload(
            user: "Dad", transmitter: "8L4CWX", commandID: "CMD", returnNotification: nil, now: now
        )
        let sent = try json(String(decoding: JSONEncoder().encode(payload), as: UTF8.self))
        #expect(sent["command_type"] as? String == "swap_sensor")
        #expect(sent["transmitter"] as? String == "8L4CWX")
        #expect(sent["command_id"] as? String == "CMD")
        #expect(sent["user"] as? String == "Dad")
        #expect(sent["timestamp"] as? Double == now.timeIntervalSince1970)
        #expect(sent["enabled"] == nil)
        // Each send is delivered on its own: a repeat is harmless, since it names the same transmitter.
        #expect(payload.apnsCollapseID == "CMD")
        #expect(TRCCommandType.swapSensor.displayName == "CGM Sensor Swap")
    }

    @Test("other commands carry no transmitter")
    func otherCommandsCarryNoTransmitter() throws {
        let payload = CommandPayload(user: "u", commandType: .bolus, timestamp: 0, bolusAmount: 1)
        let sent = try json(String(decoding: JSONEncoder().encode(payload), as: UTF8.self))
        #expect(sent["transmitter"] == nil)
    }

    // MARK: When it is offered

    @Test("offered only for a Trio under Trio Remote Control that lists swap_sensor")
    func offeredWhenTrioListsIt() {
        let listed = ["bolus", "meal", "swap_sensor"]
        #expect(SensorSwapRemote.isOffered(remoteType: .trc, device: "Trio", remoteCommands: listed))
        #expect(!SensorSwapRemote.isOffered(remoteType: .trc, device: "Trio", remoteCommands: ["bolus", "meal", "set_smoothing"]))
        #expect(!SensorSwapRemote.isOffered(remoteType: .trc, device: "Trio", remoteCommands: []))
        #expect(!SensorSwapRemote.isOffered(remoteType: .trc, device: "Loop", remoteCommands: listed))
        #expect(!SensorSwapRemote.isOffered(remoteType: .loopAPNS, device: "Trio", remoteCommands: listed))
        #expect(!SensorSwapRemote.isOffered(remoteType: .none, device: "Trio", remoteCommands: listed))
    }

    // MARK: openaps.cgmSensors

    @Test("reads the two sensors of a devicestatus")
    func readsTwoSensors() throws {
        let sensors = try #require(try TrioSensors(json: json("""
        {"active":"8LW6JL","activeSince":"2023-11-14T22:13:20.500Z","secondary":"8L4CWX","secondaryReady":true,
         "secondaryGlucose":104,"secondaryDate":"2023-11-14T22:13:20Z"}
        """)))
        #expect(sensors.active == "8LW6JL")
        #expect(sensors.secondary == "8L4CWX")
        #expect(sensors.secondaryReady)
        #expect(sensors.secondaryGlucose == 104)
        #expect(sensors.secondaryDate == Date(timeIntervalSince1970: 1_700_000_000))
        let since = try #require(sensors.activeSince)
        #expect(abs(since.timeIntervalSince1970 - 1_700_000_000.5) < 0.01)
    }

    @Test("one sensor: no secondary sensor, never swapped, nothing to swap to")
    func readsOneSensor() throws {
        let sensors = try #require(try TrioSensors(json: json(#"{"active":"8LW6JL","secondaryReady":false}"#)))
        #expect(sensors == TrioSensors(active: "8LW6JL"))
        #expect(sensors.secondary == nil)
        #expect(sensors.activeSince == nil)
        #expect(!sensors.secondaryReady)
    }

    @Test("a secondary sensor without a current reading is not ready, also when the status does not say")
    func readsASecondarySensorWithoutAReading() throws {
        let warmingUp = try #require(try TrioSensors(json: json(#"{"active":"8LW6JL","secondary":"8L4CWX","secondaryReady":false}"#)))
        #expect(warmingUp.secondary == "8L4CWX")
        #expect(!warmingUp.secondaryReady)
        #expect(warmingUp.secondaryGlucose == nil)
        #expect(warmingUp.secondaryDate == nil)
        let unsaid = try #require(try TrioSensors(json: json(#"{"active":"8LW6JL","secondary":"8L4CWX"}"#)))
        #expect(!unsaid.secondaryReady)
    }

    @Test("no object, or none that names a transmitter, means the swap is not available")
    func absentMeansNotAvailable() throws {
        #expect(TrioSensors(json: nil) == nil)
        #expect(TrioSensors(json: NSNull()) == nil)
        #expect(TrioSensors(json: "8LW6JL") == nil)
        #expect(try TrioSensors(json: json(#"{"secondary":"8L4CWX","secondaryReady":true}"#)) == nil)
        #expect(try TrioSensors(json: json(#"{"active":"  "}"#)) == nil)
    }

    @Test("a secondary sensor that is the active transmitter is none, and a fractional reading is rounded")
    func readsOddValues() throws {
        let same = try #require(try TrioSensors(json: json(#"{"active":"8LW6JL","secondary":"8lw6jl","secondaryReady":true,"secondaryGlucose":99}"#)))
        #expect(same == TrioSensors(active: "8LW6JL"))
        let rounded = try #require(try TrioSensors(json: json(#"{"active":"A1","secondary":"B2","secondaryReady":true,"secondaryGlucose":103.6}"#)))
        #expect(rounded.secondaryGlucose == 104)
        let unreadable = try #require(try TrioSensors(json: json(#"{"active":"A1","secondary":"B2","secondaryReady":true,"secondaryGlucose":0,"secondaryDate":"soon"}"#)))
        #expect(unreadable.secondaryGlucose == nil)
        #expect(unreadable.secondaryDate == nil)
    }

    @Test("a Trio build from before the fields were renamed says backup, and is read the same")
    func readsTheFieldsUnderTheirOldNames() throws {
        let before = try #require(try TrioSensors(json: json("""
        {"active":"8LW6JL","backup":"8L4CWX","backupReady":true,"backupGlucose":104,"backupDate":"2023-11-14T22:13:20Z"}
        """)))
        let after = try #require(try TrioSensors(json: json("""
        {"active":"8LW6JL","secondary":"8L4CWX","secondaryReady":true,"secondaryGlucose":104,"secondaryDate":"2023-11-14T22:13:20Z"}
        """)))
        #expect(before == after)
        #expect(before.secondary == "8L4CWX")
        #expect(before.secondaryReady)
        #expect(before.secondaryGlucose == 104)
        #expect(before.secondaryDate == Date(timeIntervalSince1970: 1_700_000_000))

        // With both, the new names count.
        let both = try #require(try TrioSensors(json: json(#"{"active":"A1","secondary":"B2","secondaryReady":false,"backup":"C3","backupReady":true}"#)))
        #expect(both.secondary == "B2")
        #expect(!both.secondaryReady)
        // A null under the new name is no value.
        let null = try #require(try TrioSensors(json: json(#"{"active":"A1","secondary":null,"backup":"C3","backupReady":true}"#)))
        #expect(null.secondary == "C3")
        #expect(null.secondaryReady)

        // The reply's sensors, the same.
        let older = try #require(SensorSwapReply(userInfo: reply("CMD", sensors: ["active": "8L4CWX", "backup": "8LW6JL", "swapped": true])))
        #expect(older.sensors == SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true))
        let newer = try #require(SensorSwapReply(userInfo: reply("CMD", sensors: ["active": "8L4CWX", "secondary": "8LW6JL", "swapped": true])))
        #expect(newer.sensors == older.sensors)
    }

    @Test("dates are read with and without fractions of a second")
    func readsDates() {
        #expect(TrioSensors.date("2023-11-14T22:13:20Z") == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(TrioSensors.date("2023-11-14T22:13:20.000Z") == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(TrioSensors.date("2023-11-14T23:13:20+01:00") == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(TrioSensors.date("yesterday") == nil)
        #expect(TrioSensors.date(1_700_000_000) == nil)
        #expect(TrioSensors.date(nil) == nil)
    }

    @Test("transmitter IDs are the same whatever their case")
    func comparesTransmitters() {
        #expect(TrioSensors.same("8L4CWX", "8l4cwx"))
        #expect(!TrioSensors.same("8L4CWX", "8LW6JL"))
        #expect(TrioSensors.same(nil, nil))
        #expect(!TrioSensors.same("8L4CWX", nil))
        #expect(!TrioSensors.same(nil, "8L4CWX"))
    }

    // MARK: Trio's reply

    private func reply(_ id: String, status: String = "success", body: String? = nil, sensors: [String: Any]? = nil) -> [AnyHashable: Any] {
        var info: [AnyHashable: Any] = ["command_type": "swap_sensor", "command_id": id, "command_status": status, "timestamp": now.timeIntervalSince1970]
        if let body {
            let alert: [String: Any] = ["title": status == "success" ? "Command Successful" : "Command Failed", "body": body]
            let aps: [String: Any] = ["alert": alert, "sound": "default", "mutable-content": 1]
            info["aps"] = aps
        }
        if let sensors { info["sensors"] = sensors }
        return info
    }

    private let swapped: [String: Any] = ["active": "8L4CWX", "secondary": "8LW6JL", "swapped": true]
    private let unchanged: [String: Any] = ["active": "8LW6JL", "secondary": "8L4CWX", "swapped": false]

    @Test("a success carries the two sensors after the swap")
    func readsASuccessfulReply() throws {
        let body = "Trio now loops from the sensor on transmitter 8L4CWX. Looping pauses until it gives two readings. Transmitter 8LW6JL is the secondary sensor."
        let read = try #require(SensorSwapReply(userInfo: reply("CMD", body: body, sensors: swapped)))
        #expect(read.commandID == "CMD")
        #expect(read.success)
        #expect(read.message == body)
        #expect(read.sensors == SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true))
        #expect(read.at == now)
    }

    @Test("a refusal carries its reason and the sensors as they stay")
    func readsARefusal() throws {
        let body = "Sensor not changed: the sensor on transmitter 8L4CWX has no current reading. It is warming up."
        let read = try #require(SensorSwapReply(userInfo: reply("CMD", status: "failed", body: body, sensors: unchanged)))
        #expect(!read.success)
        #expect(read.message == body)
        #expect(read.sensors == SensorSwapReply.Sensors(active: "8LW6JL", secondary: "8L4CWX", swapped: false))

        let oneSensor = try #require(SensorSwapReply(userInfo: reply("CMD", status: "failed", body: "Sensor not changed: Trio reads one sensor only.", sensors: ["active": "8LW6JL", "swapped": false])))
        #expect(oneSensor.sensors == SensorSwapReply.Sensors(active: "8LW6JL", secondary: nil, swapped: false))
    }

    @Test("a reply without sensors or words is still a reply; other pushes are none")
    func readsBareAndForeignReplies() throws {
        let bare = try #require(SensorSwapReply(userInfo: reply("CMD", status: "failed")))
        #expect(bare.sensors == nil)
        #expect(bare.message == nil)
        #expect(!bare.success)

        var plain = reply("CMD")
        plain["aps"] = ["alert": "Command successful"]
        #expect(SensorSwapReply(userInfo: plain)?.message == "Command successful")
        plain["timestamp"] = nil
        #expect(SensorSwapReply(userInfo: plain)?.at == nil)

        #expect(SensorSwapReply(userInfo: ["command_type": "set_smoothing", "command_id": "CMD", "command_status": "success"]) == nil)
        #expect(SensorSwapReply(userInfo: ["command_type": "swap_sensor", "command_status": "success"]) == nil)
        #expect(SensorSwapReply(userInfo: ["command_type": "swap_sensor", "command_id": "", "command_status": "success"]) == nil)
        #expect(SensorSwapReply(userInfo: ["command_type": "swap_sensor", "command_id": "CMD"]) == nil)
        #expect(SensorSwapReply(userInfo: [:]) == nil)
    }

    // MARK: What the screen says and offers

    private var two: TrioSensors {
        TrioSensors(active: "8LW6JL", secondary: "8L4CWX", secondaryReady: true, secondaryGlucose: 104, secondaryDate: now.addingTimeInterval(-180))
    }

    private func screen(_ shown: SensorSwapRemote.Shown) -> SensorSwapScreen {
        let now = now
        return SensorSwapScreen(shown, now: now, glucose: { "\($0)" }, time: { "\(Int($0.timeIntervalSince(now) / 60)) min" })
    }

    @Test("two sensors, the secondary one ready: both are named, and the swap goes to the secondary one")
    func screenWithAReadySecondarySensor() {
        let screen = screen(.status(two, at: now.addingTimeInterval(-120)))
        #expect(screen.activeLine == "Looping from 8LW6JL")
        #expect(screen.secondaryLine == "Secondary Sensor: 8L4CWX · 104 at -3 min")
        #expect(screen.sourceLine == "As of Trio's status at -2 min.")
        #expect(screen.sinceLine == nil)
        #expect(screen.buttonTitle == "Loop from 8L4CWX")
        #expect(screen.target == "8L4CWX")
        #expect(screen.note == nil)
        #expect(SensorSwapText.confirmation(target: "8L4CWX", active: screen.active) == "Loop from 8L4CWX instead of 8LW6JL?")
    }

    @Test("since when Trio loops from the sensor shows when Trio says it")
    func screenSaysSinceWhen() {
        var sensors = two
        sensors.activeSince = now.addingTimeInterval(-3600)
        #expect(screen(.status(sensors, at: now)).sinceLine == "Since -60 min")
    }

    @Test("a secondary sensor without a current reading: no swap, and the screen says why")
    func screenWithASecondarySensorThatIsNotReady() {
        let warmingUp = TrioSensors(active: "8LW6JL", secondary: "8L4CWX", secondaryReady: false)
        let screen = screen(.status(warmingUp, at: now.addingTimeInterval(-60)))
        #expect(screen.secondaryLine == "Secondary Sensor: 8L4CWX · no current reading")
        #expect(screen.buttonTitle == "Loop from 8L4CWX")
        #expect(screen.target == nil)
        #expect(screen.note == "The sensor on 8L4CWX has no current reading, so Trio would refuse the swap.")
    }

    @Test("one sensor: no swap, and the screen says why")
    func screenWithOneSensor() {
        let screen = screen(.status(TrioSensors(active: "8LW6JL"), at: now))
        #expect(screen.activeLine == "Looping from 8LW6JL")
        #expect(screen.secondaryLine == "Secondary Sensor: none")
        #expect(screen.buttonTitle == "Swap Sensors")
        #expect(screen.target == nil)
        #expect(screen.note == SensorSwapText.oneSensor)
    }

    @Test("an old status says how old it is and leaves the decision to Trio")
    func screenWithAnOldStatus() {
        let old = now.addingTimeInterval(-25 * 60)
        let ready = screen(.status(two, at: old))
        #expect(ready.sourceLine == "Trio's last status is 25 min old (-25 min). The sensors may have changed since.")
        #expect(ready.target == "8L4CWX")
        #expect(ready.note == "Trio's status is old, so the secondary sensor's reading is not known. Trio refuses the swap when the secondary sensor has no current reading.")

        // What an old status said about the secondary sensor's reading is no reason to refuse here.
        let notReadyThen = screen(.status(TrioSensors(active: "8LW6JL", secondary: "8L4CWX", secondaryReady: false), at: old))
        #expect(notReadyThen.target == "8L4CWX")
        #expect(notReadyThen.note == ready.note)

        // Without a secondary sensor there is still no transmitter to name.
        let oneSensor = screen(.status(TrioSensors(active: "8LW6JL"), at: old))
        #expect(oneSensor.target == nil)
        #expect(oneSensor.note == SensorSwapText.oneSensor)

        // Fifteen minutes is not old yet.
        #expect(screen(.status(two, at: now.addingTimeInterval(-15 * 60))).note == nil)
        // A status whose time is unreadable is taken as it is.
        let undated = screen(.status(two, at: nil))
        #expect(undated.sourceLine == "As of Trio's latest status.")
        #expect(undated.target == "8L4CWX")
    }

    @Test("Trio's reply shows its two sensors before the status has them")
    func screenFromAReply() {
        let sensors = SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true)
        let screen = screen(.reply(sensors, at: now.addingTimeInterval(-60)))
        #expect(screen.activeLine == "Looping from 8L4CWX")
        #expect(screen.secondaryLine == "Secondary Sensor: 8LW6JL")
        #expect(screen.sourceLine == "As Trio replied at -1 min. Its next status adds the secondary sensor's reading.")
        #expect(screen.target == "8LW6JL")
        #expect(screen.note == "Trio's status has not caught up with its reply yet. Trio refuses the swap when the secondary sensor has no current reading.")

        let alone = self.screen(.reply(SensorSwapReply.Sensors(active: "8LW6JL", secondary: nil, swapped: false), at: now))
        #expect(alone.secondaryLine == "Secondary Sensor: none")
        #expect(alone.target == nil)
        #expect(alone.note == SensorSwapText.oneSensor)
    }

    @Test("the result names both transmitters")
    func resultText() {
        let swapped = SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true)
        #expect(SensorSwapText.result(swapped) == "Looping from 8L4CWX. Secondary Sensor: 8LW6JL.")
        #expect(SensorSwapText.result(SensorSwapReply.Sensors(active: "8LW6JL", secondary: nil, swapped: false)) == "Looping from 8LW6JL. Secondary Sensor: none.")

        let done = SensorSwapRemote.Outcome(success: true, message: "Trio now loops from the sensor on transmitter 8L4CWX.", sensors: swapped)
        #expect(done.headline == "Looping from 8L4CWX. Secondary Sensor: 8LW6JL.")
        #expect(done.detail == SensorSwapText.swappedNote)

        let already = SensorSwapRemote.Outcome(success: true, message: "Trio already loops from the sensor on transmitter 8L4CWX.",
                                               sensors: SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: false))
        #expect(already.headline == "Looping from 8L4CWX. Secondary Sensor: 8LW6JL.")
        #expect(already.detail == SensorSwapText.unchangedNote)

        let refused = SensorSwapRemote.Outcome(success: false, message: "Sensor not changed: Trio reads one sensor only.",
                                               sensors: SensorSwapReply.Sensors(active: "8LW6JL", secondary: nil, swapped: false))
        #expect(refused.headline == "Sensor not changed: Trio reads one sensor only.")
        #expect(refused.detail == "Looping from 8LW6JL. Secondary Sensor: none.")

        let silent = SensorSwapRemote.Outcome(success: false, message: SensorSwapRemote.noReplyMessage, sensors: nil)
        #expect(silent.headline == SensorSwapRemote.noReplyMessage)
        #expect(silent.detail == nil)
    }

    @Test("no text for the user says backup: the second sensor is the Secondary Sensor, as in Trio")
    func noTextSaysBackup() {
        let old = now.addingTimeInterval(-25 * 60)
        let notReady = TrioSensors(active: "8LW6JL", secondary: "8L4CWX", secondaryReady: false)
        let states: [SensorSwapRemote.Shown] = [
            .status(two, at: now), .status(two, at: old), .status(two, at: nil),
            .status(notReady, at: now), .status(notReady, at: old),
            .status(TrioSensors(active: "8LW6JL"), at: now),
            .reply(SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true), at: now),
            .reply(SensorSwapReply.Sensors(active: "8LW6JL", secondary: nil, swapped: false), at: now),
        ]
        var texts = [
            SensorSwapText.pauseNote, SensorSwapText.swappedNote, SensorSwapText.unchangedNote, SensorSwapText.oneSensor,
            SensorSwapText.refusesWithoutReading, SensorSwapRemote.noReplyMessage, SensorSwapRemote.seenMessage,
            SensorSwapText.confirmation(target: "8L4CWX", active: "8LW6JL"),
            SensorSwapText.result(SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true)),
            SensorSwapText.result(SensorSwapReply.Sensors(active: "8LW6JL", secondary: nil, swapped: false)),
        ]
        for state in states {
            let shown = screen(state)
            texts += [shown.activeLine, shown.secondaryLine, shown.sourceLine, shown.buttonTitle, shown.sinceLine ?? "", shown.note ?? ""]
        }
        for text in texts {
            #expect(!text.lowercased().contains("backup"), "\(text)")
        }
        #expect(screen(.status(two, at: now)).secondaryLine.hasPrefix("Secondary Sensor: "))
        #expect(screen(.status(TrioSensors(active: "8LW6JL"), at: now)).secondaryLine == "Secondary Sensor: none")
    }

    @Test("ages read in minutes, hours and days")
    func ageText() {
        #expect(SensorSwapText.age(25 * 60) == "25 min")
        #expect(SensorSwapText.age(59 * 60 + 59) == "59 min")
        #expect(SensorSwapText.age(3 * 3600 + 120) == "3 h")
        #expect(SensorSwapText.age(3 * 86400) == "3 days")
        #expect(SensorSwapText.age(-30) == "0 min")
    }

    // MARK: A command, from the send to its result

    /// The latest devicestatus, as the remote under test reads it.
    private final class Status {
        var report: TrioSensorsReport?
        var sent: [(transmitter: String, commandID: String)] = []
        var sendResult: (Bool, String?)?
        var fetches = 0
    }

    private func remote(_ status: Status) -> SensorSwapRemote {
        SensorSwapRemote(
            sender: { transmitter, commandID, completion in
                status.sent.append((transmitter, commandID))
                if let result = status.sendResult { completion(result.0, result.1) }
            },
            latestReport: { status.report },
            fetchStatus: { status.fetches += 1 },
            fetchDelays: [0.05]
        )
    }

    /// Lets what was handed to the main queue run: a reply is taken there, wherever it came from.
    private func settle() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func report(_ sensors: TrioSensors?, minutesAgo: Double) -> TrioSensorsReport {
        TrioSensorsReport(sensors: sensors, at: now.addingTimeInterval(-minutesAgo * 60))
    }

    private var after: TrioSensors {
        TrioSensors(active: "8L4CWX", secondary: "8LW6JL", secondaryReady: true, secondaryGlucose: 110, secondaryDate: now)
    }

    @Test("the send names the secondary sensor and waits for Trio")
    func sendWaitsForTrio() {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let remote = remote(status)
        #expect(remote.phase == .idle)
        #expect(remote.shown(status.report) == .status(two, at: status.report?.at))

        remote.send(transmitter: "8L4CWX")
        #expect(status.sent.count == 1)
        #expect(status.sent.first?.transmitter == "8L4CWX")
        #expect(remote.phase == .sending(target: "8L4CWX"))
        #expect(remote.isSending)
        // Nothing changed yet: the screen still shows what the status says.
        #expect(remote.shown(status.report) == .status(two, at: status.report?.at))
    }

    @Test("Trio's reply shows its sensors at once, and the status takes over when it says the same")
    func replyShowsAtOnce() async {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "CMD", now: now)

        remote.noteReply(reply("OTHER", body: "Not ours", sensors: swapped))
        await settle()
        #expect(remote.phase == .sending(target: "8L4CWX"))

        remote.take(SensorSwapReply(commandID: "CMD", success: true, message: "Trio now loops from the sensor on transmitter 8L4CWX.",
                                    sensors: SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true)), now: now)
        let sensors = SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true)
        #expect(remote.phase == .finished(SensorSwapRemote.Outcome(success: true, message: "Trio now loops from the sensor on transmitter 8L4CWX.", sensors: sensors)))
        #expect(!remote.isSending)
        // The status still names the sensors as they were: the reply is the newer word.
        #expect(remote.shown(status.report) == .reply(sensors, at: now))

        // The same status again changes nothing.
        remote.check(status.report, now: now)
        #expect(remote.shown(status.report) == .reply(sensors, at: now))

        // Trio's upload after the swap: the status has caught up and has the secondary sensor's reading too.
        status.report = report(after, minutesAgo: 0)
        remote.check(status.report, now: now)
        #expect(remote.replied == nil)
        #expect(remote.shown(status.report) == .status(after, at: now))
        // The result stays until the screen is left.
        #expect(remote.phase == .finished(SensorSwapRemote.Outcome(success: true, message: "Trio now loops from the sensor on transmitter 8L4CWX.", sensors: sensors)))
        remote.dismissResult()
        #expect(remote.phase == .idle)
    }

    @Test("the reply through the notification path counts once")
    func replyCountsOnce() async {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "CMD", now: now)
        remote.noteReply(reply("CMD", body: "Trio now loops from the sensor on transmitter 8L4CWX.", sensors: swapped))
        await settle()
        guard case let .finished(outcome) = remote.phase else {
            Issue.record("expected a result, got \(remote.phase)")
            return
        }
        #expect(outcome.success)
        #expect(outcome.sensors == SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true))
        #expect(remote.replied?.sensors.active == "8L4CWX")

        // The same push, delivered again when its banner is tapped, is not a second result.
        remote.dismissResult()
        remote.noteReply(reply("CMD", body: "Trio now loops from the sensor on transmitter 8L4CWX.", sensors: swapped))
        await settle()
        #expect(remote.phase == .idle)
    }

    @Test("a refusal shows Trio's reason, and the sensors stay as the status has them")
    func refusalShowsTheReason() async {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "CMD", now: now)
        let reason = "Sensor not changed: the sensor on transmitter 8L4CWX has no current reading. Its last reading is 14 minutes old."
        remote.noteReply(reply("CMD", status: "failed", body: reason, sensors: unchanged))
        await settle()
        #expect(remote.phase == .finished(SensorSwapRemote.Outcome(
            success: false, message: reason, sensors: SensorSwapReply.Sensors(active: "8LW6JL", secondary: "8L4CWX", swapped: false)
        )))
        // The reply names the sensors the status names: the status, which has more, stays on screen.
        #expect(remote.replied == nil)
        #expect(remote.shown(status.report) == .status(two, at: status.report?.at))
    }

    @Test("a refusal that names other sensors than the status shows Trio's")
    func refusalWithOtherSensors() async {
        let status = Status()
        status.report = report(two, minutesAgo: 40)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "CMD", now: now)
        remote.noteReply(reply("CMD", status: "failed", body: "Sensor not changed: Trio reads one sensor only.", sensors: ["active": "8LW6JL", "swapped": false]))
        await settle()
        let alone = SensorSwapReply.Sensors(active: "8LW6JL", secondary: nil, swapped: false)
        #expect(remote.replied?.sensors == alone)
        guard case let .reply(shown, _) = remote.shown(status.report) else {
            Issue.record("expected Trio's reply on screen")
            return
        }
        #expect(shown == alone)
    }

    @Test("a reply without sensors leaves the status on screen")
    func replyWithoutSensors() async {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "CMD", now: now)
        remote.noteReply(reply("CMD", status: "failed"))
        await settle()
        #expect(remote.phase == .finished(SensorSwapRemote.Outcome(success: false, message: "Trio did not change the sensor.", sensors: nil)))
        #expect(remote.replied == nil)
        #expect(remote.shown(status.report) == .status(two, at: status.report?.at))
    }

    @Test("a status well after the reply is the newer word, whatever it says")
    func aMuchLaterStatusTakesOver() {
        let sensors = SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true)
        let replied = SensorSwapRemote.Replied(sensors: sensors, at: now)
        #expect(!SensorSwapRemote.overtakes(nil, replied))
        #expect(!SensorSwapRemote.overtakes(report(two, minutesAgo: 2), replied))
        #expect(!SensorSwapRemote.overtakes(report(two, minutesAgo: -1), replied))
        #expect(SensorSwapRemote.overtakes(report(two, minutesAgo: -3), replied))
        #expect(SensorSwapRemote.overtakes(report(nil, minutesAgo: -3), replied))
        #expect(!SensorSwapRemote.overtakes(report(nil, minutesAgo: 0), replied))
        #expect(SensorSwapRemote.overtakes(report(after, minutesAgo: 30), replied))
        // The same sensor looped from, another secondary: not the same word.
        #expect(!SensorSwapRemote.overtakes(report(TrioSensors(active: "8L4CWX"), minutesAgo: 0), replied))
    }

    @Test("a reply read late is as old as Trio says: a status since then is the newer word")
    func aReplyReadLate() async {
        // The swap was half an hour ago. Since then the sensors were swapped back on the phone itself.
        let status = Status()
        status.report = report(two, minutesAgo: 1)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "CMD", now: now.addingTimeInterval(-31 * 60))
        var late = reply("CMD", body: "Trio now loops from the sensor on transmitter 8L4CWX.", sensors: swapped)
        late["timestamp"] = now.addingTimeInterval(-30 * 60).timeIntervalSince1970
        remote.noteReply(late)
        await settle()
        guard case let .finished(outcome) = remote.phase else {
            Issue.record("expected a result, got \(remote.phase)")
            return
        }
        #expect(outcome.success)
        #expect(remote.replied == nil)
        #expect(remote.shown(status.report) == .status(two, at: status.report?.at))
    }

    @Test("a reply dated ahead of this device's clock counts as of now")
    func aReplyFromAClockAhead() {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "CMD", now: now)
        let sensors = SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true)
        remote.take(SensorSwapReply(commandID: "CMD", success: true, message: nil, sensors: sensors, at: now.addingTimeInterval(90)), now: now)
        #expect(remote.replied == SensorSwapRemote.Replied(sensors: sensors, at: now))
        #expect(remote.phase == .finished(SensorSwapRemote.Outcome(success: true, message: "Trio confirmed the command.", sensors: sensors)))
    }

    @Test("no reply in two minutes says so; a late reply still counts")
    func timeoutThenALateReply() async {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "CMD", now: now)
        remote.expire()
        #expect(remote.phase == .finished(SensorSwapRemote.Outcome(success: false, message: SensorSwapRemote.noReplyMessage, sensors: nil)))
        #expect(remote.shown(status.report) == .status(two, at: status.report?.at))

        remote.noteReply(reply("CMD", body: "Trio now loops from the sensor on transmitter 8L4CWX.", sensors: swapped))
        await settle()
        guard case let .finished(outcome) = remote.phase else {
            Issue.record("expected a result, got \(remote.phase)")
            return
        }
        #expect(outcome.success)
        #expect(remote.replied?.sensors.active == "8L4CWX")
    }

    @Test("a later status that shows the sensor asked for confirms a command that got no reply")
    func aStatusConfirmsWithoutTheReply() async {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "CMD", now: now)

        // The status known at the send, read again, says nothing about the command.
        remote.check(status.report, now: now)
        #expect(remote.phase == .sending(target: "8L4CWX"))
        // A later one that still loops from the old sensor does not either.
        remote.check(report(two, minutesAgo: 0), now: now)
        #expect(remote.phase == .sending(target: "8L4CWX"))

        status.report = TrioSensorsReport(sensors: after, at: now.addingTimeInterval(20))
        remote.check(status.report, now: now.addingTimeInterval(25))
        #expect(remote.phase == .finished(SensorSwapRemote.Outcome(
            success: true, message: SensorSwapRemote.seenMessage, sensors: SensorSwapReply.Sensors(active: "8L4CWX", secondary: "8LW6JL", swapped: true)
        )))
        #expect(remote.shown(status.report) == .status(after, at: now.addingTimeInterval(20)))

        // The reply, when it comes after all, has Trio's own words.
        remote.noteReply(reply("CMD", body: "Trio now loops from the sensor on transmitter 8L4CWX.", sensors: swapped))
        await settle()
        guard case let .finished(outcome) = remote.phase else {
            Issue.record("expected a result, got \(remote.phase)")
            return
        }
        #expect(outcome.message == "Trio now loops from the sensor on transmitter 8L4CWX.")
        #expect(remote.replied == nil)
    }

    @Test("a status confirms after the timeout too, but not a change too late to be the command's")
    func aStatusConfirmsOnlyInTime() {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let late = remote(status)
        late.begin(target: "8L4CWX", commandID: "CMD", now: now)
        late.expire()
        late.check(TrioSensorsReport(sensors: after, at: now.addingTimeInterval(300)), now: now.addingTimeInterval(305))
        guard case let .finished(outcome) = late.phase else {
            Issue.record("expected a result, got \(late.phase)")
            return
        }
        #expect(outcome.success)
        #expect(outcome.message == SensorSwapRemote.seenMessage)

        let tooLate = remote(status)
        tooLate.begin(target: "8L4CWX", commandID: "CMD", now: now)
        tooLate.expire()
        tooLate.dismissResult()
        tooLate.check(TrioSensorsReport(sensors: after, at: now.addingTimeInterval(3600)), now: now.addingTimeInterval(3605))
        #expect(tooLate.phase == .idle)
    }

    @Test("a status whose time is unreadable confirms nothing")
    func anUndatedStatusConfirmsNothing() {
        let status = Status()
        status.report = TrioSensorsReport(sensors: two, at: nil)
        let known = remote(status)
        known.begin(target: "8L4CWX", commandID: "CMD", now: now)
        // Whether this one came after the status known at the send cannot be told.
        known.check(TrioSensorsReport(sensors: after, at: now.addingTimeInterval(20)), now: now.addingTimeInterval(25))
        #expect(known.phase == .sending(target: "8L4CWX"))

        status.report = report(two, minutesAgo: 2)
        let dated = remote(status)
        dated.begin(target: "8L4CWX", commandID: "CMD", now: now)
        dated.check(TrioSensorsReport(sensors: after, at: nil), now: now.addingTimeInterval(25))
        #expect(dated.phase == .sending(target: "8L4CWX"))

        #expect(SensorSwapRemote.isLater(report(after, minutesAgo: 0), than: nil))
        #expect(SensorSwapRemote.isLater(report(after, minutesAgo: 0), than: report(two, minutesAgo: 2)))
        #expect(!SensorSwapRemote.isLater(report(after, minutesAgo: 2), than: report(two, minutesAgo: 2)))
        #expect(!SensorSwapRemote.isLater(report(after, minutesAgo: 5), than: report(two, minutesAgo: 2)))
    }

    @Test("the status known at the send does not confirm a swap back")
    func anOldStatusDoesNotConfirmASwapBack() async {
        // Trio replied that it loops from 8L4CWX; the status read last still says 8LW6JL.
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "ONE", now: now)
        remote.noteReply(reply("ONE", body: "Swapped", sensors: swapped))
        await settle()
        #expect(remote.replied != nil)

        // The swap back names 8LW6JL, which that old status shows as looped from.
        remote.begin(target: "8LW6JL", commandID: "TWO", now: now)
        remote.check(status.report, now: now)
        #expect(remote.phase == .sending(target: "8LW6JL"))
    }

    @Test("a command that did not reach Trio says why")
    func sendFailure() async {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        status.sendResult = (false, "Missing required fields for command: deviceToken")
        let remote = remote(status)
        remote.send(transmitter: "8L4CWX")
        await settle()
        #expect(remote.phase == .finished(SensorSwapRemote.Outcome(success: false, message: "Missing required fields for command: deviceToken", sensors: nil)))

        // A push that APNs took changes nothing by itself: Trio's reply is what counts.
        status.sendResult = (true, nil)
        remote.send(transmitter: "8L4CWX")
        await settle()
        #expect(remote.phase == .sending(target: "8L4CWX"))
        // Each send has a command id of its own, so Trio answers a retry too.
        #expect(status.sent.count == 2)
        #expect(status.sent[0].commandID != status.sent[1].commandID)
    }

    @Test("while Trio's reply is ahead of the status, the status is fetched")
    func theReplyAsksForTheStatus() async throws {
        let status = Status()
        status.report = report(two, minutesAgo: 2)
        let remote = remote(status)
        remote.begin(target: "8L4CWX", commandID: "CMD", now: now)
        remote.noteReply(reply("CMD", body: "Swapped", sensors: swapped))
        await settle()
        #expect(status.fetches == 0)
        try await Task.sleep(for: .milliseconds(500))
        #expect(status.fetches == 1)

        // Once the status has caught up there is nothing left to fetch for.
        let caughtUp = self.remote(status)
        caughtUp.begin(target: "8L4CWX", commandID: "CMD", now: now)
        status.report = report(after, minutesAgo: 0)
        caughtUp.noteReply(reply("CMD", body: "Swapped", sensors: swapped))
        await settle()
        #expect(caughtUp.replied == nil)
        try await Task.sleep(for: .milliseconds(500))
        #expect(status.fetches == 1)
    }

    @Test("without a status or a reply there is nothing to show")
    func nothingToShow() {
        let remote = remote(Status())
        #expect(remote.shown(nil) == nil)
        #expect(remote.shown(TrioSensorsReport(sensors: nil, at: now)) == nil)
    }
}
