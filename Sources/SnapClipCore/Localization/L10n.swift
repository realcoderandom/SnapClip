import Foundation

/// Both the SwiftPM-packaged app and the native Xcode target put translations
/// in the main bundle. An unpackaged executable uses the Chinese default values.
public struct L10n: Sendable {
    static let current = L10n(bundle: .main, locale: appLocale(in: .main))
    public static var locale: Locale { current.formattingLocale }

    private let bundle: Bundle
    private let formattingLocale: Locale

    init(bundle: Bundle, locale: Locale) {
        self.bundle = bundle
        formattingLocale = locale
    }

    private static func appLocale(in bundle: Bundle) -> Locale {
        // The UI language can differ from the user's preferred language when
        // the app falls back. Preserve their region, calendar and hour cycle.
        // A bare executable can report "en" even with no localized resources.
        let available = bundle.localizations
        let language = bundle.preferredLocalizations.first(where: available.contains) ?? "zh-Hans"
        let appLanguage = Locale.Language.Components(identifier: language)
        var components = Locale.Components(locale: .current)
        components.languageComponents.languageCode = appLanguage.languageCode
        components.languageComponents.script = appLanguage.script
        return Locale(components: components)
    }

    public static func text(_ key: StaticString, _ defaultValue: String.LocalizationValue) -> String {
        current.string(key, defaultValue)
    }

    func string(_ key: StaticString, _ defaultValue: String.LocalizationValue) -> String {
        String(localized: key, defaultValue: defaultValue, bundle: bundle, locale: formattingLocale)
    }
}
