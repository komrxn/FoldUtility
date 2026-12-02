import FoldCore
import Foundation

struct SavedSettings: Codable {
    var schemaVersion = 2
    var tuningByStyle: [String: Tuning] = Dictionary(
        uniqueKeysWithValues: EffectStyle.allCases.map { ($0.rawValue, Tuning.defaults(for: $0)) })
    var selectedStyle: EffectStyle = .frost
    var appliedStyle: EffectStyle = .frost
    var enabledIntent = false
    var soundEnabled = false
    var holdEffect = false
    var language: AppLanguage = .english
    func sanitized() -> SavedSettings {
        var result = self
        result.tuningByStyle = Dictionary(
            uniqueKeysWithValues: EffectStyle.allCases.map {
                ($0.rawValue, (tuningByStyle[$0.rawValue] ?? Tuning.defaults(for: $0)).sanitized())
            })
        return result
    }
}
final class Preferences {
    static let storageKey = "fold.settings.v1"
    private let defaults: UserDefaults
    private(set) var loadWarning: String?
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func load() -> SavedSettings {
        loadWarning = nil
        guard let data = defaults.data(forKey: Self.storageKey) else { return migrateLegacy() }
        do {
            guard data.count <= 64 * 1024 else { throw CocoaError(.fileReadTooLarge) }
            var saved = try JSONDecoder().decode(SavedSettings.self, from: data)
            guard (1...2).contains(saved.schemaVersion) else { throw CocoaError(.fileReadCorruptFile) }
            if saved.schemaVersion == 1 {
                // Old values were UV strengths, not camera/depth settings.
                // Preserve styles, working angles, blur and user intent.
                for key in Array(saved.tuningByStyle.keys) {
                    saved.tuningByStyle[key]?.perspective = Tuning().perspective
                    saved.tuningByStyle[key]?.stretch = Tuning().stretch
                }
                saved.schemaVersion = 2
            }
            return saved.sanitized()
        } catch {
            loadWarning =
                "Saved settings could not be read. Defaults were restored: \(error.localizedDescription)"
            return SavedSettings()
        }
    }
    func save(_ settings: SavedSettings) throws {
        let data = try JSONEncoder().encode(settings.sanitized())
        guard data.count <= 64 * 1024 else { throw CocoaError(.fileWriteUnknown) }
        defaults.set(data, forKey: Self.storageKey)
    }
    private func migrateLegacy() -> SavedSettings {
        var saved = SavedSettings()
        guard defaults.object(forKey: "style") != nil else { return saved }
        let index = min(2, max(0, defaults.integer(forKey: "style")))
        saved.selectedStyle = EffectStyle.allCases[index]
        saved.appliedStyle = saved.selectedStyle
        var tuning = Tuning()
        if let value = defaults.object(forKey: "perspective") as? Double { tuning.perspective = value }
        if let value = defaults.object(forKey: "blur") as? Double { tuning.blur = value }
        if let value = defaults.object(forKey: "shadow") as? Double { tuning.shadow = value }
        if let value = defaults.object(forKey: "clearAngle") as? Double { tuning.workingAngle = value }
        saved.tuningByStyle[saved.selectedStyle.rawValue] = tuning.sanitized()
        saved.enabledIntent = defaults.bool(forKey: "enabled")
        saved.soundEnabled = defaults.bool(forKey: "sound")
        return saved
    }
}
