import FoldCore
import XCTest

@testable import FoldUtility

final class PreferencesTests: XCTestCase {
    func testOldGeometryDoesNotWeakenStationaryPlaneAndOtherSettingsSurvive() throws {
        let defaults = try store()
        var old = SavedSettings()
        old.schemaVersion = 1
        old.enabledIntent = true
        old.language = .russian
        var tuning = Tuning()
        tuning.perspective = 0.19
        tuning.stretch = 0.10
        tuning.blur = 0.48
        tuning.workingAngle = 110
        old.tuningByStyle[EffectStyle.silk.rawValue] = tuning
        defaults.set(try JSONEncoder().encode(old), forKey: Preferences.storageKey)
        let preferences = Preferences(defaults: defaults)
        let loaded = preferences.load()
        let migrated = try XCTUnwrap(loaded.tuningByStyle[EffectStyle.silk.rawValue])
        XCTAssertEqual(migrated.perspective, 0.5)
        XCTAssertEqual(migrated.stretch, 0)
        XCTAssertEqual(migrated.blur, 0.48)
        XCTAssertEqual(migrated.workingAngle, 110)
        XCTAssertTrue(loaded.enabledIntent)
        XCTAssertEqual(loaded.language, .russian)
        try preferences.save(loaded)
        XCTAssertEqual(preferences.load().schemaVersion, 2)
        XCTAssertEqual(preferences.load().tuningByStyle[EffectStyle.silk.rawValue], migrated)
    }

    func testPerStyleRoundTrip() throws {
        let defaults = try store()
        let preferences = Preferences(defaults: defaults)
        var saved = SavedSettings()
        var silk = Tuning()
        silk.perspective = 0.33
        saved.tuningByStyle[EffectStyle.silk.rawValue] = silk
        saved.selectedStyle = .silk
        try preferences.save(saved)
        XCTAssertEqual(preferences.load().tuningByStyle[EffectStyle.silk.rawValue], silk)
        XCTAssertEqual(preferences.load().selectedStyle, .silk)
    }
    func testCorruptPrefsAndNaNAreSanitized() throws {
        let defaults = try store()
        let preferences = Preferences(defaults: defaults)
        defaults.set(Data("{broken".utf8), forKey: Preferences.storageKey)
        XCTAssertEqual(preferences.load().selectedStyle, .frost)
        XCTAssertNotNil(preferences.loadWarning)
        var saved = SavedSettings()
        var tuning = Tuning()
        tuning.blur = .nan
        tuning.stretch = .infinity
        tuning.workingAngle = 999
        saved.tuningByStyle[EffectStyle.frost.rawValue] = tuning
        try preferences.save(saved)
        let loaded = try XCTUnwrap(preferences.load().tuningByStyle[EffectStyle.frost.rawValue])
        XCTAssertEqual(loaded.blur, 0.05)
        XCTAssertEqual(loaded.stretch, 0)
        XCTAssertEqual(loaded.workingAngle, 120)
    }
    func testLanguagePersists() throws {
        let defaults = try store()
        let preferences = Preferences(defaults: defaults)
        var saved = SavedSettings()
        saved.language = .russian
        try preferences.save(saved)
        XCTAssertEqual(Preferences(defaults: defaults).load().language, .russian)
    }
    @MainActor func testResetUsesDefaults() throws {
        let model = AppModel(
            defaults: try store(),
            sensor: LidSensor(transport: SensorTransportDouble(result: .success([1, 114, 0]))))
        model.draftTuning.blur = 0.9
        model.resetDraft()
        XCTAssertEqual(model.draftTuning, Tuning.defaults(for: model.selectedStyle))
        model.disable()
        model.sensor.stop()
    }
    @MainActor func testDraftDoesNotAffectAppliedUntilApplyAndManualPlayNeverCaptures() async throws {
        let backend = CaptureBackendDouble()
        let model = AppModel(
            defaults: try store(),
            sensor: LidSensor(transport: SensorTransportDouble(result: .success([1, 114, 0]))),
            backend: backend, permission: PermissionCoordinator(preflight: { false }, request: { false }))
        model.studioVisible = true
        try await Task.sleep(for: .milliseconds(150))
        let applied = model.appliedTuning
        model.draftTuning.perspective = 0.11
        model.playPreview()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.appliedTuning, applied)
        XCTAssertFalse(backend.lookupPending)
        XCTAssertEqual(model.capture.frameCount, 0)
        await model.applyDraft()
        XCTAssertEqual(model.appliedTuning.perspective, 0.11)
        model.draftTuning.perspective = 0.99
        XCTAssertEqual(model.appliedTuning.perspective, 0.11)
        model.disable()
        model.sensor.stop()
    }
    @MainActor func testUnappliedStyleSelectionDoesNotChangeRestoredDesktop() throws {
        let defaults = try store()
        let preferences = Preferences(defaults: defaults)
        var saved = SavedSettings()
        saved.appliedStyle = .silk
        saved.selectedStyle = .frost
        var tuning = Tuning()
        tuning.perspective = 0.33
        saved.tuningByStyle[EffectStyle.silk.rawValue] = tuning
        try preferences.save(saved)
        let model = AppModel(
            defaults: defaults,
            sensor: LidSensor(transport: SensorTransportDouble(result: .success([1, 114, 0]))))
        XCTAssertEqual(model.selectedStyle, .frost)
        XCTAssertEqual(model.appliedStyle, .silk)
        XCTAssertEqual(model.appliedTuning.perspective, 0.33)
        model.draftTuning.blur = 0.42
        model.selectedStyle = .silk
        model.selectedStyle = .frost
        XCTAssertEqual(model.draftTuning.blur, 0.42)
        XCTAssertEqual(model.appliedTuning.perspective, 0.33)
        model.disable()
        model.sensor.stop()
    }
    private func store() throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: "FoldUtilityTests.\(UUID().uuidString)"))
    }
}
