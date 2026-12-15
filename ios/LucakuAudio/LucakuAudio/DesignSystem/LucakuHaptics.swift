import UIKit

/// The app's haptic vocabulary.
///
/// There was none. Not one `UIImpactFeedbackGenerator` or
/// `UINotificationFeedbackGenerator` anywhere -- selecting a topic, confirming
/// onboarding, starting playback and failing a save were all silent to the
/// touch. Haptics are one of the clearest signals separating an app that feels
/// native from one that feels like a web page in a frame, and on a product
/// whose whole surface is "tap a thing, it is yours now", the tap is the
/// moment worth confirming.
///
/// Deliberately small. Four meanings, named for what happened rather than how
/// hard it buzzes, so call sites read as intent and the feel can be tuned in
/// one place:
///
/// - `selection()` -- a reversible pick: a chip, a voice, a tone.
/// - `tap()`       -- a committed action: send, play, pause.
/// - `success()`   -- the thing the customer wanted now exists.
/// - `failure()`   -- it did not, and they need to do something.
///
/// Used sparingly on purpose. Haptics stop meaning anything if everything
/// buzzes, so rows that merely navigate stay silent -- iOS already gives those
/// a highlight.
///
/// The system handles the rest: haptics are suppressed automatically in Low
/// Power Mode, when the customer turns off System Haptics, and on hardware
/// without a Taptic Engine, so there is nothing to check here.
enum LucakuHaptics {

    /// A reversible selection changed -- a suggestion chip, a voice, a tone.
    static func selection() {
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        generator.selectionChanged()
    }

    /// A committed action: sending a message, play, pause.
    static func tap() {
        impact(.light)
    }

    /// Something the customer asked for now exists: a topic saved, onboarding
    /// finished, an episode ready.
    static func success() {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
    }

    /// It did not work and they have to act -- a save that failed, a form that
    /// will not submit. Pairs with a message on screen; never on its own,
    /// because a buzz alone does not say what went wrong.
    static func failure() {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.error)
    }

    private static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred()
    }
}
