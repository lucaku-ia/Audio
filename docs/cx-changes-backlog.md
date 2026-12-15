# CX / UX change list

Everything suggested across both review passes on 2026-12-15, in one place.

The first pass walked login, onboarding, Home, Interests, Profile and an
episode end to end in the simulator against production. The second pass
answered three questions Juan asked directly — look and feel, the logo, and
whether the language setting changes anything — and each turned up something
the first pass had missed.

Two items are already done and are marked as such. Everything else is open.

Status key: **DONE** · **OPEN**

---

## Done

| # | Change | Where |
|---|---|---|
| 1 | Home says when it is showing everybody's news instead of yours, and names the topics it found nothing on | `HomeNewsViews.swift`, `HomeNews.swift`, `APINewsRepository.swift` |
| 2 | Onboarding avatar is recognisable as the `lucaku.` mark — the accent dot was `accent` on `primaryFill`, which are the same colour, so it was invisible | `OnboardingView.swift` |

---

## Open — before anyone outside the team tries it

These are the ones where a stranger would conclude the product is broken or
careless. Nothing else matters as much.

### 3. Stop discarding explicit taps when the model is unreachable

`OnboardingView.swift`, in `done()`: `if vm.activeRequestCount < 1`. A tap on
a predefined suggestion chip only counts if an LLM round trip succeeded. When
the model is unreachable, selections vanish and the flow ends with "I need at
least one topic" — after the person has just tapped three.

A tap on a chip you wrote needs no interpretation. Record it locally and
reconcile later.

### 4. Rewrite user-facing error copy

"I could not reach the model just now" is engineer language on the customer's
screen. Nobody outside the team knows what "the model" is. It also appears for
failures that changed nothing, which trains people to distrust the app.

Say what it means for them, and only when something actually went wrong.

### 5. Stop clearing typed text when a send fails

The one moment someone has invested effort is the moment the app throws it
away. Keep the text in the field.

### 6. Add a voice preview to the voice picker

This is an audio product. Choosing between Valentina and Andrés is the single
most consequential decision in onboarding, and it is made blind, from two lines
of prose. The rows even carry a waveform icon that looks playable and is not.

### 7. Explain a short episode instead of silently delivering one

Requested 10 minutes, received 2 minutes and 2 stories. Profile shows
"Length: 10 min" directly above a card stamped "2 min". Nothing explains the
gap.

Part of a wider pattern: the app shows the happy path or stays quiet, and quiet
gets read as broken.

### 8. Make the Google button honest

It is full-width and prominent, and tapping it shows a **red error**: "Sign in
with Google is coming soon." Nothing went wrong — red is for failure. Either
finish it, or make it visibly unavailable instead of looking live and failing.

### 9. Link Terms and Privacy at the point of consent

They are plain text on the signup screen. Both documents exist and are reachable
from Profile → Account & privacy, so this is purely a missing link where the
person is actually agreeing to them.

---

## Open — before the App Store

### 10. Sign in with Apple

No `ASAuthorization` anywhere in the codebase. Apple requires it as soon as you
offer any other third-party sign-in, so this becomes blocking the moment Google
works. Apple's own guidance also prefers it.

### 11. Stop the mini-player and tab bar covering content

Both float over the scroll view with no matching bottom inset, so the last rows
sit underneath them. Pad the scroll content by the height of whatever is
floating.

### 12. Fix the truncation

"Culture & entertainm…", "Add your own, like your club, or…", and several news
headlines. Allow two lines, or shorten the strings.

---

## Open — the localisation gap

### 13. Finish the language decision on the iOS side

This is not an open question. The README's "Language (es/en)" section already
records the decision:

> one language setting per customer drives **the app UI**, the audio voice, the
> episode script, the news and every server-originated message. [...] the old
> "UI is English only" rule is superseded.

The backend shipped its half. `i18n.py` has `language_for`, a message catalog,
per-language news, and localised server messages. **The iOS app never shipped
its half.** There is no `.strings`, no `.xcstrings`, no `.lproj`, no
`NSLocalizedString`, no `String(localized:)` — all 321 UI strings are hardcoded
English literals, and the onboarding conversation has zero Spanish copy.

The backend's signup default is `es`.

So a Colombian user gets Spanish audio and Spanish news wrapped in an English
app, onboarded entirely in English — against a decision that was already made
and written down. The settings row describes the narrow behaviour accurately
("what your episodes and news are written in"), which is honest about the
current state and inconsistent with the documented intent.

The work is a `Localizable.xcstrings` catalog, replacing the literals, Spanish
copy for the onboarding script, and driving `Locale` from `Cliente.idioma`
rather than the device. It is large but entirely mechanical, and it is the
single biggest gap between what the product says it does and what it does.

---

## Open — to reach the bar Juan is aiming for

### 14. Rebuild Interests around what each topic produced

This is the one that turns a dead tab into a reason to open the app.

Today it is a read-only receipt: three rows, then roughly two-thirds of an empty
screen. Chips look tappable and are inert. Nvidia is filed under **"Other"**.
The taxonomy contradicts onboarding's ("Markets & economy" / "Sports" / "Other"
versus "Technology & AI" / "Local news").

It echoes what you typed instead of showing what the product did with it — how
many stories each topic produced, when it last appeared in an episode, what it
found this week. That is also the natural home for editing a topic, pausing it,
or asking for more depth.

### 15. Add haptics

There is not one `UIImpactFeedbackGenerator`, `UINotificationFeedbackGenerator`
or `.sensoryFeedback` in the codebase. Selecting a topic, confirming onboarding,
marking a story read, starting playback — all silent to the touch.

This is among the strongest signals separating "native" from "a website in an
app", and among the cheapest things on this list.

### 16. Support Dynamic Type

321 hardcoded font sizes. Someone who raises text size in iOS Settings sees no
change at all. Apple treats this as table stakes and it is an accessibility
requirement.

### 17. Fix the void at the top of the onboarding chat

The conversation starts pinned to the bottom with a large empty area above it.
Start the content at the top, or centre it until the thread grows.

### 18. Let the login preview card play a real sample

The sign-in screen describes the product well. Hearing thirty seconds of it
would do more than any amount of copy — and it is the one screen where someone
is deciding whether to bother.

---

## Separate investigation, not a UI change

### 19. Why does the news pipeline return nothing for mainstream topics?

Real Madrid, Nvidia and Colombian economy all returned zero matches, and
Colombian economy produced no episode block at all. Three mainstream topics
finding nothing suggests a coverage gap that no amount of interface work will
fix.

Change #1 makes the gap honest. It does not make it smaller.

---

## What was verified working

Worth recording, because these were open questions:

- The full pipeline ran in production and the episode **played back**, which
  confirms **ElevenLabs is funded and working** — the last unverified dependency.
- Account deletion and data export are both correctly implemented (App Store
  requirements).
- The onboarding tone picker — four styles, each with a real sample sentence
  written in that voice — is better than most funded apps ship.
- The news list was rebuilt onto `List` + `NavigationLink` + `.swipeActions`
  specifically to get Apple's touch arbitration rather than fight it. That is a
  detail only someone who cares makes.
