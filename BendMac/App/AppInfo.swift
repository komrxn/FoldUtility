import Foundation

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
    }
    static var privacyURL: URL? {
        webURL(Bundle.main.object(forInfoDictionaryKey: "FoldPrivacyPolicyURL") as? String)
    }
    static var supportURL: URL? {
        webURL(Bundle.main.object(forInfoDictionaryKey: "FoldSupportURL") as? String)
    }
    static func webURL(_ value: String?) -> URL? {
        guard let value, let components = URLComponents(string: value),
            components.scheme == "https", let host = components.host, host.contains("."),
            components.user == nil, components.password == nil
        else { return nil }
        return components.url
    }
}
