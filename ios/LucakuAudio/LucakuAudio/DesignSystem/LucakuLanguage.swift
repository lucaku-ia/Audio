import Foundation
import SwiftUI

/// Which language the app's own interface is in.
///
/// The README's "Language (es/en)" section decided this a while ago: one
/// setting per customer drives "the app UI, the audio voice, the episode
/// script, the news and every server-originated message", and it says in so
/// many words that the old "UI is English only" rule is superseded. The
/// backend shipped its half -- `i18n.py`, a message catalog, per-language
/// news. The app never did: every string was an English literal, the
/// onboarding conversation had no Spanish at all, and `Cliente.idioma`
/// defaults to `es`. So the typical customer got Spanish audio and Spanish
/// news wrapped in an English app, and was onboarded entirely in English.
///
/// ## Why the bundle is swapped rather than the environment locale
///
/// `.environment(\.locale, …)` is the tidy-looking answer and it is not a
/// reliable one: it governs formatting, and whether it also redirects
/// `LocalizedStringKey` lookup has varied between SwiftUI releases. Swapping
/// the class of `Bundle.main` redirects `localizedString(forKey:value:table:)`
/// itself, which is the single funnel every lookup goes through --
/// `Text("…")`, `String(localized:)`, `Button("…")`, `.navigationTitle("…")`.
/// Hundreds of existing call sites keep working untouched, and the language
/// is whatever the customer chose rather than whatever the phone is set to.
/// That last part matters here: a Colombian customer with an English phone
/// still asked Lucaku for Spanish.
///
/// The alternative -- rewriting every call site to go through a lookup
/// function -- is several hundred mechanical edits, each one a chance to miss
/// a string, with no way to tell afterwards which were missed.
@MainActor
final class LucakuLanguage: ObservableObject {
    static let shared = LucakuLanguage()

    private static let storageKey = "lucaku.ui.language"

    /// The language the interface is drawn in.
    ///
    /// Published so a change redraws the app. The bundle swap alone does not
    /// invalidate SwiftUI's view identity, so views already on screen would
    /// keep their old strings until something else happened to redraw them;
    /// `ContentView` keys off `id` to force a clean rebuild.
    @Published private(set) var current: ProfileLanguage

    /// Changes whenever the language does. Used as a `.id(…)` so SwiftUI
    /// rebuilds the tree instead of reusing views holding resolved strings.
    var id: String { current.rawValue }

    private init() {
        // Persisted, so the first frame after launch is already in the right
        // language. Waiting for the profile to load would show an English
        // flash on every cold start for a Spanish customer.
        let saved = UserDefaults.standard.string(forKey: Self.storageKey)
        let initial = saved.flatMap(ProfileLanguage.init(rawValue:)) ?? Self.deviceDefault
        current = initial
        Self.installBundleSwap()
        Self.pointBundle(at: initial)
    }

    /// The phone's language, when Lucaku speaks it; English otherwise.
    ///
    /// Spanish phone -> Spanish. English phone -> English. Anything else --
    /// Portuguese, French, Japanese -- lands on English, because English is
    /// the one of our two a non-Spanish speaker is likelier to read. The
    /// earlier version of this treated "not English" as "Spanish", which sent
    /// a Brazilian customer into a Spanish app for no reason.
    ///
    /// Only the starting point. Once someone picks a language in Profile that
    /// choice wins, on every device and every launch, however the phone is
    /// set.
    static var deviceDefault: ProfileLanguage {
        for tag in Locale.preferredLanguages {
            // "es-419", "es_CO", "en-GB" -- compare the language subtag only.
            let language = tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased()
            if language == "es" { return .es }
            if language == "en" { return .en }
        }
        return .en
    }

    /// Point the interface at `language`. Safe to call with the current value.
    func set(_ language: ProfileLanguage) {
        guard language != current else { return }
        UserDefaults.standard.set(language.rawValue, forKey: Self.storageKey)
        Self.pointBundle(at: language)
        current = language
    }

    /// Follow the customer's saved preference once their profile arrives.
    func follow(_ language: ProfileLanguage?) {
        guard let language else { return }
        set(language)
    }

    // MARK: - The bundle swap

    private static var installed = false

    private static func installBundleSwap() {
        guard !installed else { return }
        installed = true
        object_setClass(Bundle.main, LocalizedBundle.self)
    }

    private static func pointBundle(at language: ProfileLanguage) {
        // `nil` when the language has no .lproj in the built product -- then
        // LocalizedBundle falls through to the normal lookup, which is the
        // right behaviour: an untranslated build shows English rather than
        // raw keys.
        let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj")
        LocalizedBundle.redirect = path.flatMap(Bundle.init(path:))
    }
}

/// `Bundle.main` with its string lookup redirected.
private final class LocalizedBundle: Bundle, @unchecked Sendable {
    /// The .lproj bundle to read from. `nil` means "behave normally".
    nonisolated(unsafe) static var redirect: Bundle?

    override func localizedString(forKey key: String, value: String?, table: String?) -> String {
        guard let redirect = LocalizedBundle.redirect else {
            return super.localizedString(forKey: key, value: value, table: table)
        }
        return redirect.localizedString(forKey: key, value: value, table: table)
    }
}
