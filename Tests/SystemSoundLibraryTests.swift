// LoopFollow
// SystemSoundLibraryTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct SystemSoundLibraryTests {
    // Paths outside the scanned folders get the plain tidied file name.

    @Test func splitsDashesAndDigits() {
        #expect(SystemSoundLibrary.displayName(for: "/test/sms-received1.caf") == "SMS Received 1")
    }

    @Test func splitsCamelCase() {
        #expect(SystemSoundLibrary.displayName(for: "/test/photoShutter.caf") == "Photo Shutter")
    }

    @Test func keepsRunsOfCapitals() {
        #expect(SystemSoundLibrary.displayName(for: "/test/SIMToolkitGeneralBeep.caf") == "SIM Toolkit General Beep")
    }

    @Test func splitsUnderscores() {
        #expect(SystemSoundLibrary.displayName(for: "/test/sms_alert_bamboo.caf") == "SMS Alert Bamboo")
    }

    @Test func fileSafeNameUsesLettersDigitsAndDashes() {
        #expect(SystemSoundLibrary.fileSafeName(for: "/System/Library/Audio/UISounds/New/Fanfare.caf")
            == "System-Library-Audio-UISounds-New-Fanfare-caf")
    }

    @Test func missingFileHasNoURL() {
        #expect(SystemSoundLibrary.url(for: "/test/not-there.caf") == nil)
    }

    @Test func systemSoundSurvivesStorage() throws {
        let sound = SoundFile.system("/System/Library/Audio/UISounds/New/Fanfare.caf")
        let data = try JSONEncoder().encode(sound)
        #expect(try JSONDecoder().decode(SoundFile.self, from: data) == sound)
    }

    @Test func builtinKeepsLegacyFormat() throws {
        let data = try JSONEncoder().encode(SoundFile.builtin("Indeed"))
        #expect(String(data: data, encoding: .utf8) == "\"Indeed\"")
    }
}
