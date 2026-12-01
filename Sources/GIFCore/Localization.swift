import Foundation

public enum L10n {
    public static let preferenceKey = "interfaceLanguage"

    public static let language = resolveLanguage(
        preference: UserDefaults.standard.string(forKey: preferenceKey),
        preferred: Locale.preferredLanguages.first ?? Bundle.main.preferredLocalizations.first
    )

    private static let bundle: Bundle = {
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
              let localized = Bundle(path: path) else { return .main }
        return localized
    }()

    public static func text(_ key: String, _ arguments: String...) -> String {
        localizedText(key, arguments: arguments, bundle: bundle)
    }

    static func resolveLanguage(preference: String?, preferred: String?) -> String {
        if let preference, preference == "en" || preference == "zh-Hant" { return preference }
        return (preferred ?? "zh-Hant").hasPrefix("zh") ? "zh-Hant" : "en"
    }

    static func localizedText(_ key: String, arguments: [String], bundle: Bundle) -> String {
        let format = bundle.localizedString(forKey: key, value: key, table: nil)
        return arguments.isEmpty ? format : String(format: format, arguments: arguments)
    }
}
