import AppKit
import FoldCore
import ServiceManagement
import XCTest

@testable import FoldUtility

final class AppLifecycleTests: XCTestCase {
    @MainActor func testOrdinaryActivationDoesNotReopenClosedStudio() throws {
        let delegate = AppDelegate()
        let model = try makeModel()
        delegate.model = model
        defer {
            delegate.settings?.orderOut(nil)
            model.studioVisible = false
            model.disable()
        }
        delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        XCTAssertNil(delegate.settings, "A regular Dock app must not reopen Studio just on activation")
        XCTAssertFalse(model.studioVisible)
    }

    @MainActor func testDockReopenRestoresStudioWithoutChangingEffectIntent() throws {
        let delegate = AppDelegate()
        let model = try makeModel()
        delegate.model = model
        defer {
            delegate.settings?.orderOut(nil)
            model.studioVisible = false
            model.disable()
        }
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        XCTAssertTrue(model.studioVisible)
        XCTAssertTrue(delegate.settings?.isVisible == true)
        XCTAssertFalse(model.wantsEnabled)
    }

    @MainActor func testOpeningClickSurvivesContinuingFreshStationaryReads() async throws {
        var plays = 0
        let sound = OpeningSoundController(play: { plays += 1 })
        sound.enabled = true
        sound.handle(.visible, workingAngle: 95)
        sound.handle(.opened, workingAngle: 95)
        sound.handle(.sample(95), workingAngle: 95)
        try await Task.sleep(for: .milliseconds(100))
        sound.handle(.sample(95), workingAngle: 95)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(plays, 1)
        sound.handle(.sample(95), workingAngle: 95)
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertEqual(plays, 1)
        sound.enabled = false
    }

    @MainActor func testClosingStudioLeavesArmedButStopsPreview() throws {
        let model = try makeModel()
        model.enable()
        model.studioVisible = true
        model.playPreview()
        model.studioVisible = false
        XCTAssertEqual(model.phase, .armed)
        XCTAssertTrue(model.wantsEnabled)
        XCTAssertFalse(model.previewPlaying)
        XCTAssertFalse(model.previewFollowsLid)
        model.disable()
    }
    @MainActor func testSavedEnableIntentRecoversAfterWakeWithoutOldFrame() throws {
        let defaults = try store()
        var saved = SavedSettings()
        saved.enabledIntent = true
        try Preferences(defaults: defaults).save(saved)
        let session = SessionMonitor(observeSystem: false)
        let model = try makeModel(defaults: defaults, session: session)
        session.set(.awake, false)
        XCTAssertEqual(model.phase, .suspended)
        XCTAssertFalse(model.frames.hasFrame)
        session.set(.awake, true)
        XCTAssertEqual(model.phase, .armed)
        XCTAssertNil(model.overlay)
        XCTAssertFalse(model.frames.hasFrame)
        model.disable()
    }
    @MainActor func testUserPauseSurvivesWake() throws {
        let session = SessionMonitor(observeSystem: false)
        let model = try makeModel(session: session)
        model.enable()
        model.disable()
        session.set(.awake, false)
        session.set(.awake, true)
        XCTAssertEqual(model.phase, .disabled)
        XCTAssertFalse(model.wantsEnabled)
    }
    @MainActor func testSessionLossClearsBeforeReconnectAndWakeCannotOverrideLock() throws {
        let session = SessionMonitor(observeSystem: false)
        let model = try makeModel(session: session)
        model.enable()
        session.set(.unlocked, false)
        XCTAssertEqual(model.phase, .suspended)
        XCTAssertFalse(model.frames.hasFrame)
        session.set(.awake, false)
        session.set(.awake, true)
        XCTAssertEqual(model.phase, .suspended)
        session.set(.unlocked, true)
        XCTAssertEqual(model.phase, .armed)
        model.disable()
    }
    @MainActor func testLoginFailureDoesNotCreateFalseCheckedState() {
        let service = LoginServiceDouble()
        let controller = LoginItemController(service: service)
        XCTAssertThrowsError(try controller.setEnabled(true))
        XCTAssertFalse(controller.enabled)
    }
    @MainActor private func makeModel(defaults: UserDefaults? = nil, session: SessionMonitor? = nil) throws
        -> AppModel
    {
        AppModel(
            defaults: try defaults ?? store(),
            sensor: LidSensor(transport: SensorTransportDouble(result: .success([1, 114, 0]))),
            permission: PermissionCoordinator(
                preflight: { true },
                request: {
                    XCTFail("No prompt expected")
                    return false
                }),
            session: session ?? SessionMonitor(observeSystem: false))
    }
    private func store() throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: "FoldUtilityTests.\(UUID().uuidString)"))
    }
}
@MainActor private final class LoginServiceDouble: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    func register() throws { throw NSError(domain: "test.login", code: 1) }
    func unregister() throws {}
}
