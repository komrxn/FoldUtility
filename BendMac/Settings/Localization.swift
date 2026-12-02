import Foundation

enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case english, russian
    var id: String { rawValue }
    var title: String { self == .english ? "English" : "Русский" }
    var locale: Locale { Locale(identifier: self == .english ? "en" : "ru") }
    func text(_ english: String, _ russian: String) -> String {
        Localization.text(english, russian: russian, language: self)
    }
}

enum Localization {
    private static let englishBundle = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(
        Bundle.init(path:))
    private static let russianBundle = Bundle.main.path(forResource: "ru", ofType: "lproj").flatMap(
        Bundle.init(path:))
    static func text(_ english: String, russian: String, language: AppLanguage) -> String {
        let bundle = language == .english ? englishBundle : russianBundle
        return bundle?.localizedString(
            forKey: english, value: language == .english ? english : russian, table: "Localizable")
            ?? (language == .english ? english : russian)
    }
}
