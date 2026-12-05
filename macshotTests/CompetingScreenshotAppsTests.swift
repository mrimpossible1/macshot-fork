import Carbon
import XCTest

final class CompetingScreenshotAppsTests: XCTestCase {

    func testMatchingBundleIDsFindsCompetingAppsAndExcludesSelf() {
        let running = [
            "com.apple.Finder",
            "pl.maketheweb.cleanshotx",
            "com.mrimpossible1.macshotty",
            "cc.ffitch.shottr",
            "pl.maketheweb.cleanshotx",
            "com.sw33tlie.macshot.macshot",
        ]
        let matches = CompetingScreenshotApps.matchingBundleIDs(
            in: running,
            excluding: "com.mrimpossible1.macshotty"
        )
        XCTAssertEqual(matches, [
            "pl.maketheweb.cleanshotx",
            "cc.ffitch.shottr",
            "com.sw33tlie.macshot.macshot",
        ])
    }

    func testMatchingBundleIDsExcludesOfficialMacshotWhenRunningAsOfficial() {
        let matches = CompetingScreenshotApps.matchingBundleIDs(
            in: ["com.sw33tlie.macshot.macshot"],
            excluding: "com.sw33tlie.macshot.macshot"
        )
        XCTAssertTrue(matches.isEmpty)
    }

    func testAutoQuitAndSuppressPromptDefaultToFalse() {
        withDefaults([
            CompetingScreenshotApps.autoQuitKey: nil,
            CompetingScreenshotApps.suppressPromptKey: nil,
        ]) {
            XCTAssertFalse(CompetingScreenshotApps.autoQuitOnLaunch)
            XCTAssertFalse(CompetingScreenshotApps.suppressPrompt)
        }
    }

    func testHotkeyManagerRecordsFailedSlotWhenChordAlreadyHeld() {
        let slot = HotkeyManager.HotkeySlot.captureLastArea
        let key = UInt32(kVK_F19)
        let mods = UInt32(cmdKey | optionKey | controlKey)

        // Hold the chord outside HotkeyManager to simulate another owner.
        var externalRef: EventHotKeyRef?
        let externalID = EventHotKeyID(signature: OSType(0x5445_5354), id: 4242)
        let holdStatus = RegisterEventHotKey(key, mods, externalID, GetApplicationEventTarget(), 0, &externalRef)
        XCTAssertEqual(holdStatus, noErr)
        defer {
            if let externalRef { UnregisterEventHotKey(externalRef) }
            HotkeyManager.shared.unregisterAll()
        }

        withDefaults([
            slot.keyCodeKey: nil,
            slot.modifiersKey: nil,
            slot.disabledKey: nil,
        ]) {
            HotkeyManager.saveHotkey(for: slot, keyCode: key, modifiers: mods)
            HotkeyManager.shared.register(slot: slot, callback: {})

            XCTAssertNotNil(HotkeyManager.shared.failedSlots[slot],
                            "conflicted hotkey must be recorded instead of silently dropped")
            XCTAssertTrue(HotkeyManager.shared.conflictedSlots.contains(slot))
            let summary = HotkeyManager.conflictSummary(for: [slot])
            XCTAssertNotNil(summary)
            XCTAssertTrue(summary?.contains("F19") == true)
        }
    }
}
