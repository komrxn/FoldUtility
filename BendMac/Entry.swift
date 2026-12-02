import AppKit
import Carbon
import FoldCore
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var model: AppModel!
    var statusItem: NSStatusItem!
    var settings: NSWindow?
    private var presentingSettings = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hosted tests exercise adapters without starting HID or a settings window.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        model = AppModel()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "macbook", accessibilityDescription: "FoldUtility")
        statusItem.button?.toolTip = "FoldUtility — desktop fold"
        let menu = NSMenu()
        menu.addItem(withTitle: "FoldUtility", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let toggle = menu.addItem(
            withTitle: "Enable / pause effect", action: #selector(toggleEffect), keyEquivalent: "")
        toggle.target = self
        let settingsItem = menu.addItem(
            withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        let preview = menu.addItem(
            withTitle: "Play preview", action: #selector(playPreview), keyEquivalent: "")
        preview.target = self
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Quit FoldUtility", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        let appMenu = NSMenu(title: "FoldUtility")
        let root = NSMenu()
        let item = root.addItem(withTitle: "FoldUtility", action: nil, keyEquivalent: "")
        item.submenu = appMenu
        let settingsCommand = appMenu.addItem(
            withTitle: model.language.text("Studio…", "Студия…"), action: #selector(openSettings),
            keyEquivalent: ",")
        settingsCommand.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: model.language.text("Quit FoldUtility", "Завершить FoldUtility"),
            action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = root.addItem(
            withTitle: model.language.text("Edit", "Правка"), action: nil, keyEquivalent: "")
        edit.submenu = NSMenu(title: "Edit")
        edit.submenu?.addItem(
            withTitle: model.language.text("Copy", "Копировать"), action: #selector(NSText.copy(_:)),
            keyEquivalent: "c")
        edit.submenu?.addItem(
            withTitle: model.language.text("Paste", "Вставить"), action: #selector(NSText.paste(_:)),
            keyEquivalent: "v")
        edit.submenu?.addItem(
            withTitle: model.language.text("Select all", "Выбрать всё"),
            action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let windowMenu = root.addItem(
            withTitle: model.language.text("Window", "Окно"), action: nil, keyEquivalent: "")
        windowMenu.submenu = NSMenu(title: "Window")
        windowMenu.submenu?.addItem(
            withTitle: model.language.text("Close", "Закрыть"), action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w")
        windowMenu.submenu?.addItem(
            withTitle: model.language.text("Minimize", "Свернуть"),
            action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.mainMenu = root
        // Login launches stay quiet. A deliberate launch opens settings even
        // when the effect is restored from the previous session.
        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        let launchedAtLogin =
            launchEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
            == keyAELaunchedAsLogInItem
        if !launchedAtLogin && !CommandLine.arguments.contains("--background") {
            openSettings()
        }
        if CommandLine.arguments.contains("--smoke") { model.enable() }
    }
    @objc func toggleEffect() { if model.wantsEnabled { model.disable() } else { model.enable() } }
    @objc func playPreview() {
        openSettings()
        model.playPreview()
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        // Ordinary activation must not undo Close or a quiet login launch.
        // Dock/relaunch reopening is handled by applicationShouldHandleReopen.
        guard model != nil, settings?.isVisible == true else { return }
        model.refreshOpenAtLogin()
    }
    @objc func openSettings() {
        guard model != nil, !presentingSettings else { return }
        presentingSettings = true
        defer { presentingSettings = false }
        model.studioVisible = true
        model.refreshOpenAtLogin()
        if settings == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false)
            window.title = "FoldUtility"
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = true
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.contentMinSize = NSSize(width: 900, height: 650)
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            window.delegate = self
            settings = window
        }
        if settings?.isMiniaturized == true { settings?.deminiaturize(nil) }
        settings?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func windowWillClose(_ notification: Notification) {
        model.studioVisible = false
    }
    func windowDidMiniaturize(_ notification: Notification) { model?.studioVisible = false }
    func windowDidDeminiaturize(_ notification: Notification) { model?.studioVisible = true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        // We restored the window ourselves; suppress AppKit's default handling.
        return false
    }
    func applicationWillTerminate(_ notification: Notification) { model?.disable(preserveIntent: true) }
}
@main enum FoldUtilityMain {
    @MainActor static func main() {
        #if !APP_STORE
            if CommandLine.arguments.contains("--benchmark") {
                do {
                    let options = try BenchmarkOptions.parse(CommandLine.arguments)
                    let app = NSApplication.shared
                    app.setActivationPolicy(.accessory)
                    Task { @MainActor in
                        let report = await BenchmarkRunner.run(options)
                        do {
                            let encoder = JSONEncoder()
                            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                            try encoder.encode(report).write(to: options.output, options: .atomic)
                            exit(report.error == nil ? 0 : 1)
                        } catch {
                            FileHandle.standardError.write(
                                Data("Benchmark output failed: \(error.localizedDescription)\n".utf8))
                            exit(1)
                        }
                    }
                    app.run()
                } catch {
                    FileHandle.standardError.write(
                        Data(
                            "Usage: --benchmark --scenario idle|active|cycles --output /absolute/metrics.json [--seconds 300] [--mode armed|paused] [--cycles 100]\n"
                                .utf8))
                    exit(2)
                }
                return
            }
            if CommandLine.arguments.contains("--sensor-check") {
                let sensor = LidSensor()
                var diagnostics = SensorDiagnostics()
                sensor.setPollingHz(10)
                sensor.start { diagnostics.record($0) }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 10))
                sensor.stop()
                let summary = diagnostics.summary(
                    modelIdentifier: SystemModel.identifier,
                    osVersion: ProcessInfo.processInfo.operatingSystemVersionString
                )
                do {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    // CLI-EXCEPTION: explicit diagnostics write a bounded JSON result to stdout.
                    FileHandle.standardOutput.write(try encoder.encode(summary))
                    FileHandle.standardOutput.write(Data("\n".utf8))
                    exit(summary.sampleCount > 0 ? 0 : 1)
                } catch {
                    FileHandle.standardError.write(Data("Sensor diagnostic encoding failed: \(error)\n".utf8))
                    exit(1)
                }
            }

            if let index = CommandLine.arguments.firstIndex(of: "--render-proof"),
                CommandLine.arguments.count > index + 1
            {
                let folder = URL(fileURLWithPath: CommandLine.arguments[index + 1])
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try RenderProof.run(folder: folder)
                    print("Rendered synthetic geometry/style proofs successfully")
                } catch {
                    print("Render failed: \(error)")
                    exit(1)
                }
                exit(0)
            }
            if CommandLine.arguments.contains("--capture-check") {
                let app = NSApplication.shared
                app.setActivationPolicy(.accessory)
                Task { @MainActor in
                    let result = await CaptureCheck.run()
                    do {
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                        FileHandle.standardOutput.write(try encoder.encode(result))
                        FileHandle.standardOutput.write(Data("\n".utf8))
                        exit(result.error == nil ? 0 : 1)
                    } catch {
                        print("Diagnostic encoding failed: \(error)")
                        exit(1)
                    }
                }
                app.run()
                return
            }
        #endif
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
