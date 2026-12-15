# CX assessment — 15 December 2026

Based on driving the real app in a simulator end to end: signup, the full
onboarding conversation, Home, and the Interests tab. Screens were exercised
against production, not read from code alone. Reference material is Apple's
Human Interface Guidelines (Onboarding, Managing accounts, Loading, Feedback),
fetched for this review.

---

## The short version

The craft here is genuinely high. The onboarding conversation is better than
most funded apps ship — the tone picker in particular is excellent. The login
screen is confident and clear. This is not an app that needs rescuing.

The problem is narrower and more serious than "some screens feel unfinished":

**The app does not visibly keep its central promise.** It says "only what you
follow", then shows a Home feed of generic business news with no indication
that nothing matched. The Interests tab, which should be the proof that the
product understands you, is a short read-only list on a two-thirds empty
screen. Both are *working as built*. That's what makes it a design problem
rather than a bug list.

Juan's instinct that Interests "isn't at the right bar" is correct, and the
reason is diagnosable: **it shows what you typed, not what the product did
with it.**

---

## 1. The most important finding: Home shows other people's news

I followed **Real Madrid**, **Nvidia**, and **Colombian economy**. Home then
showed eleven stories: Fed rate-hike fears, Brent crude, oil prices, Bitcoin.
Every one tagged "Economy & business". Nothing about Real Madrid. Nothing about
Nvidia. Nothing specific to Colombia.

This is deliberate. From `backend/app/api/routes/news.py`:

> When nothing matches, the list is empty and `no_follow_match` is true so the
> app can fall back to the whole feed, which it requests with `scope=all`.

The fallback itself is a reasonable engineering decision — an empty Home on day
one would be worse. **The problem is that the app never says it fell back.**
The heading reads "Your news". The subtitle reads "11 unread". A new customer's
honest reading is: *this is what Lucaku found for me.* It isn't. It's the
undifferentiated feed, and the differentiator — the thing worth paying for — is
invisible at the exact moment it's being judged.

Two consequences, both bad:

- The promise on the login screen ("only what you follow") is contradicted by
  the first screen after signup.
- Nobody can tell the difference between "we're still working" and "we have
  nothing for you", so a thin-coverage day looks identical to a broken product.

**What to do.** Say what's happening, in the app's own voice. Something like a
line under "Your news": *"Nothing on your topics yet today — here's what else
is moving. Your episode is still being researched."* And when there is a
match, label it: *"3 stories on Real Madrid, Nvidia and Colombian economy."*

That single change converts a silent failure into visible, honest work — and
costs nothing but copy and a flag the backend already sends.

The deeper issue it exposes: the news pipeline had **zero** items for three
mainstream topics. That's a coverage problem worth its own investigation,
separate from this review.

---

## 2. The Interests tab

### What's there

Three rows: a category, an icon, and a chip with the topic name. An Edit
button. A conversational input at the bottom ("Add, remove or change
anything") — which is a genuinely good idea and the best thing on the screen.

### Why it doesn't feel finished

**It's a receipt, not a workspace.** Everything on it is an echo of what you
typed during onboarding. It tells you nothing you didn't already know, so there
is no reason to return to it — and a tab you never return to feels dead.

Specific problems, in order of how much they cost:

1. **Two-thirds of the screen is empty.** Three rows, then roughly 700 points
   of white. This is the single biggest driver of the "not at the right bar"
   feeling. Emptiness reads as unfinished, regardless of what's above it.

2. **Nothing is tappable.** I tapped "Real Madrid" — nothing. The topic chips
   look interactive (pill-shaped, raised) and are inert. That's a false
   affordance, and it's the moment a careful user decides the screen is a stub.

3. **The categorisation visibly fails.** Nvidia is filed under **"Other"**.
   For a product whose entire proposition is that it understands your
   interests, "Other" is the worst possible label — it says *I don't know what
   this is.* It should be Technology & AI, which the onboarding flow correctly
   identified minutes earlier.

4. **The taxonomy contradicts onboarding.** Onboarding said "Technology & AI"
   and "Local news". Interests says "Markets & economy", "Sports", "Other".
   Same topics, different names, ten minutes apart.

5. **No evidence of work.** There is no "last updated", no story count, no
   "appeared in 4 of your last 5 episodes", no sample of what was found. The
   customer cannot tell whether a topic is productive or dead weight.

6. **Icon colours look arbitrary** — green for Markets, dark navy for Sports,
   dark for Other — with no system behind them.

### What would raise the bar

The reframe: **Interests should show what each topic is doing for you, not
what you called it.**

Per topic, the things a person would actually want:

- When it last produced something, and how much ("4 stories this week")
- A one-line sample of the most recent finding
- Whether it's quiet, and the option to act on that
- Tap to see everything that topic has produced
- A clear, honest state for a topic that has found nothing yet

That fills the empty screen with substance rather than padding, gives a reason
to return, and — most importantly — makes the research visible. The work is
already happening; the app just isn't showing it.

The conversational input at the bottom should stay. It's the right idea and
it's consistent with the rest of the product.

---

## 3. Onboarding

### What's genuinely very good

- **The tone picker.** Four styles, each with a real sample sentence written in
  that voice, using a plausible story. This is show-don't-tell done properly
  and it's the strongest screen in the app.
- **Topic confirmation.** "Here's what I understood. Did I get it right?" with
  an X to remove each item. Correct instinct: confirm an interpretation before
  acting on it.
- **The guided path works without the model.** Tapping "Guide me" gives a
  deterministic category grid. Good resilience.
- **Localised suggestions.** Millonarios FC, Atlético Nacional, Egan Bernal,
  Copa Libertadores. The product feels like it knows where you are.
- **Progress is signalled** — "1 of 2", "Next: Sports", a typing indicator.
- **Multiple exits** — "I'm done with details", "I'm done, skip the rest".
  Apple explicitly asks for onboarding to be skippable; this complies.

Against Apple's guidance ("design a brief, enjoyable experience that doesn't
require people to memorise a lot of information"), the flow is in good shape.

### What's wrong

1. **A large empty void on the first screen.** The chat anchors to the bottom,
   so the opening messages sit at the bottom of an otherwise blank screen.
   Chat UIs do this because history grows upward — but on first run there is no
   history, and the result is that the very first impression of the product is
   mostly white space. Anchor the first turn to the top, or fill the space with
   something that earns it.

2. **An explicit tap can be silently discarded.** This is the serious one. When
   the model was unreachable, I selected two categories and a suggestion chip,
   and at the end was told *"I need at least one topic to build your first
   episode"* — everything was gone. The cause is in
   `OnboardingView.swift` (`vm.activeRequestCount < 1`): a chip tap is only
   recorded if a model call succeeds.

   A tap on a predefined chip is unambiguous structured input. It needs no
   interpretation and should never depend on an LLM round trip. Record it
   locally, sync when possible.

3. **Error copy is engineer-facing.** *"I could not reach the model just now."*
   A customer does not know what "the model" is. Something like *"I'm having
   trouble thinking right now — try that again in a moment"* stays in the
   assistant's voice.

4. **Failed input is destroyed.** When the send failed, my typed text was
   cleared from the input. The user retypes from scratch. Keep the text on
   failure, always.

5. **Errors appear for failures that didn't matter.** "I could not reach the
   model" appeared mid-flow, twice, and the conversation carried on regardless.
   An error the user can neither act on nor needs to know about should not be
   in the transcript.

6. **The voice picker has no preview.** You choose between "Valentina — warm,
   calm female voice" and "Andrés — clear, steady male voice" **without
   hearing either.** On a product whose entire output is a voice, this is the
   most consequential choice in onboarding, and it's made blind. The tone
   picker gets a sample; the voice picker must too.

7. **One topic came back uncategorised.** In the confirmation card, Nvidia and
   Colombian economy had category labels; Real Madrid had none. Either always
   show one or never show one — a missing label reads as a glitch.

8. **Text truncation in several places.** "Culture & entertainm…" in the
   category grid; "Add your own, like your club, or…" in a placeholder.

---

## 4. The sign-in screen

### What's good

Strong. A confident wordmark, a real value proposition ("Your news, told your
way" / "A short daily audio episode about only what you follow"), and — the
best touch — a preview card showing an episode with a waveform and "7:00 AM ·
8 min". That card communicates the product in one glance.

Apple asks you to "explain the benefits of creating an account… display this
message in your sign-in view". This does that well.

Also correct:

- Password fields are wired to iOS keychain — the system offered "Use Strong
  Password?" unprompted.
- Inline validation ("Passwords need at least 8 characters") appears as you
  type, not after submission.
- The primary button is disabled until the form is valid, with a clear state
  change.
- "Forgot password?" now works (built today).

### What's wrong

1. **The Google button is a trap.** It's full-width, prominent, carries the
   Google logo — and tapping it shows a **red error**: "Sign in with Google is
   coming soon." Nothing went wrong; red is for failure. Either build it,
   remove it, or mark it visibly as unavailable. A prominent control that
   errors on tap is also a plausible App Store rejection.

2. **"Terms and Privacy Policy" is plain text, not links.** You're asked to
   agree to documents you cannot open. Both documents *do* exist — they're
   reachable from Profile → Account & privacy — so this is purely a missing
   link at the one moment consent is actually given. Cheap to fix, and a
   likely review question if left.

3. **No Sign in with Apple.** Apple's guidance is explicit: if you require an
   account, prefer Sign in with Apple. Separately, App Store rule 4.8 requires
   it once you offer a third-party login such as Google — so the moment the
   Google button becomes real, this becomes a hard blocker. Worth building
   alongside it, not after.

4. **Sign-in is required before anything can be seen.** Apple: *"Delay sign-in
   for as long as possible. People often abandon apps when they're forced to
   sign in before they can do anything useful."* The preview card softens this,
   and for a personalised daily product an account is genuinely required — but
   making that preview card **play a real sample episode** would let someone
   hear the product before committing. That's the single highest-leverage
   change available on this screen.

---

## 5. The episode itself

The full pipeline works. Research, script and audio all ran in production
during this review, and the result played back correctly — which also confirms
ElevenLabs is funded and working, the last unverified dependency.

Two things about the result are worth flagging:

1. **The length preference is not honoured.** I asked for a **10 minute**
   episode. The episode produced was **2 minutes, 2 stories**. Profile shows
   "Length: 10 min" directly above a history card stamped "2 min" — the app
   contradicts itself on one screen. Whether the right fix is to generate more,
   or to explain why today's was short ("only 2 stories matched — 2 min"), it
   cannot stay silent. A customer who asked for ten minutes and got two will
   conclude the product didn't work.

2. **One of three topics produced nothing.** The episode covered Real Madrid
   and Nvidia; Colombian economy is absent, with no explanation anywhere. Same
   principle: say so.

Both point at the same underlying gap — **the app never explains a shortfall.**
It shows the happy path or stays quiet, and quiet gets read as broken.

---

## 6. Cross-cutting

- **No audio anywhere before signup.** An audio product should be audible
  before you commit. The login preview card and the voice picker are both
  silent.
- **Truncation recurs** across several screens — categories, news headlines,
  placeholders. Worth one dedicated pass at narrow widths.
- **Thumbnails repeat.** Every news story in the feed used the same generic
  chart glyph, which makes a varied feed look monotonous.
- **The mini-player and tab bar sit on top of content.** On Profile and Home,
  the floating player and tab bar cover the rows beneath them — "Account &
  privacy" was half-hidden, and a news headline was unreadable behind the
  player. Scroll content needs bottom padding equal to both.
- **Account deletion is correctly implemented** (iOS and backend, with
  confirmation, a clear "can't be undone" warning, and cascading deletes).
  This is an App Store requirement and it's done properly — verified by
  deleting the review account at the end of this session.
- **"Export my data"** is present and well described. Also a good sign for
  review.

---

## Priorities

**Do before anyone outside tries it**

1. Tell the truth on Home when the feed has fallen back. Copy change plus a
   flag that already exists.
2. Fix the Google button — remove it, or disable it visibly. It currently
   shows an error for a non-error.
3. Make Terms and Privacy Policy real links.
4. Stop discarding explicit taps when the model is unreachable; stop clearing
   typed text on failure.
5. Explain a short episode rather than silently delivering 2 minutes against a
   10-minute setting.

**Do before the App Store**

6. Sign in with Apple — required as soon as Google works.
7. Rewrite user-facing error copy out of engineer language.
8. Pad scroll content so the mini-player and tab bar stop covering rows.

**Do to reach the bar Juan is aiming for**

9. Rebuild Interests around what each topic has produced, not what it's
   called. This is the one that turns a dead tab into a reason to open the app.
10. Add voice preview to the voice picker.
11. Fix the void at the top of the onboarding chat.
12. Fix "Other" for Nvidia, and align the Interests taxonomy with onboarding's.
13. Let the login preview card play a real sample episode.

**Separate investigation**

14. Why did the news pipeline have nothing for Real Madrid, Nvidia, or
    Colombian economy, and why did Colombian economy produce no episode block?
    Mainstream topics returning zero matches suggests a coverage gap that no
    amount of UI work will fix.
