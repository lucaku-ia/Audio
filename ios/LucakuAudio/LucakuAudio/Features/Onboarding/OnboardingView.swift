import Combine
import SwiftUI

/// Onboarding as a chat with Lucaku (screens spec 2.1-2.12).
///
/// There is no welcome screen: after Create account a chat opens. Lucaku's
/// bubbles sit on the left, the customer's on the right, and interactive cards
/// (understood topics, suggestions, category tiles, option rows, a summary)
/// appear inside the conversation. The input bar is always visible, with a mic
/// that dictates on-device (`SpeechService`, SFSpeechRecognizer) and fills the
/// field live.
///
/// The backend state machine is unchanged and still drives resume
/// (`OnboardingViewModel`): consent -> interests -> requests -> delivery ->
/// sound -> confirm -> notifications -> tour. The chat maps onto it:
///   - 2.1 / 2.3-2.8 (topics) write standing requests through `/requests`;
///   - 2.9 / 2.10 only collect values locally; they are saved with the same
///     two profile writes at "Start my Lucaku" (2.11), so "Change delivery or
///     style" can loop back without needing a backwards step transition;
///   - 2.12 runs the confirm step, then completes the notifications step with
///     "off" (the push-permission ask is meant to move to after Home) and the
///     tour step, then goes to Home. Its task lives on the whole step and a
///     "Try again" button follows any failed attempt, so it can never be a
///     dead-end spinner (see `StartingCard`).
struct OnboardingView: View {
    @EnvironmentObject private var session: SessionStore
    @StateObject private var flow: OnboardingChatFlow
    @StateObject private var speech = SpeechService()

    @State private var input = ""
    @State private var listenError: String?
    @FocusState private var inputFocused: Bool

    init(onFinished: @escaping () -> Void) {
        _flow = StateObject(wrappedValue: OnboardingChatFlow(onFinished: onFinished))
    }

    var body: some View {
        ZStack {
            LucakuColor.bg.ignoresSafeArea()

            switch flow.vm.loadState {
            case .idle, .loading:
                ProgressView().tint(LucakuColor.textSecondary)
            case .failed(let message):
                failedView(message)
            case .loaded:
                chat
            }
        }
        .task { await begin() }
        .onDisappear {
            speech.stopSpeaking()
            speech.stopListening()
        }
        .alert("Couldn't listen", isPresented: Binding(
            get: { listenError != nil },
            set: { if !$0 { listenError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(listenError ?? "")
        }
    }

    private func begin() async {
        flow.tokenProvider = { [weak session] in session?.accessToken }
        await flow.begin()
    }

    private func failedView(_ message: String) -> some View {
        VStack(spacing: LucakuSpacing.sp3) {
            Text("Couldn't load onboarding")
                .font(LucakuTypography.headline)
                .foregroundStyle(LucakuColor.textPrimary)
                .lineLimit(2)
            Text(message)
                .font(LucakuTypography.footnote)
                .foregroundStyle(LucakuColor.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(4)
            Button("Retry") { Task { await begin() } }
                .font(LucakuTypography.callout.weight(.semibold))
                .foregroundStyle(LucakuColor.textPrimary)
        }
        .padding(LucakuSpacing.sp6)
    }

    // MARK: - Chat

    private var chat: some View {
        ScrollViewReader { proxy in
            ScrollView {
                StatusBarFadeAnchor()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(flow.messages.enumerated()), id: \.element.id) { index, message in
                        MessageRow(message: message, showAvatar: showAvatar(at: index))
                            .padding(.top, topGap(at: index))
                    }
                    if flow.isTyping {
                        TypingRow().padding(.top, 8)
                    }
                    promptView.padding(.top, 8)
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, LucakuSpacing.sp4)
                .padding(.top, LucakuSpacing.sp3)
                .padding(.bottom, LucakuSpacing.sp4)
            }
            // A conversation hangs off the bottom of the screen; it does not
            // start at the top with a void beneath it. That void was most of
            // what made this screen feel unfinished.
            .defaultScrollAnchor(.bottom)
            .statusBarFade()
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: flow.messages.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: flow.isTyping) { _, _ in scrollToBottom(proxy) }
            .onChange(of: flow.prompt) { _, _ in scrollToBottom(proxy) }
            .onChange(of: flow.vm.addedTopics.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: flow.unsentText) { _, text in restoreUnsentText(text) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ChatHeader(status: flow.statusLine)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            inputBar
        }
    }

    /// The avatar sits only on the last bubble of a Lucaku run.
    private func showAvatar(at index: Int) -> Bool {
        let messages = flow.messages
        guard messages[index].role == .lucaku else { return false }
        if index == messages.count - 1 { return !flow.isTyping }
        return messages[index + 1].role != .lucaku
    }

    private func topGap(at index: Int) -> CGFloat {
        let messages = flow.messages
        guard index > 0 else { return 0 }
        return messages[index - 1].role == messages[index].role ? 0 : 8
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(LucakuMotion.house) { proxy.scrollTo("bottom", anchor: .bottom) }
    }

    @ViewBuilder
    private var promptView: some View {
        switch flow.prompt {
        case .none:
            EmptyView()
        case .start:
            StartChoices(flow: flow)
        case .understood:
            UnderstoodCard(flow: flow)
        case .suggestions:
            SuggestionsCard(flow: flow)
        case .categories:
            CategoriesCard(flow: flow)
        case .detail:
            DetailCard(flow: flow)
        case .time:
            TimeCard(flow: flow)
        case .length:
            LengthCard(flow: flow)
        case .style:
            StyleCard(flow: flow)
        case .voice:
            VoiceCard(flow: flow)
        case .summary:
            SummaryCard(flow: flow)
        case .starting:
            StartingCard(flow: flow)
        }
    }

    // MARK: - Input bar

    private var hint: String? {
        if speech.isListening { return "Listening… tap the mic again to stop" }
        return flow.inputHint
    }

    private var inputIsEmpty: Bool {
        input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var inputBar: some View {
        VStack(spacing: 6) {
            if speech.isListening, !speech.transcript.isEmpty {
                ListeningStrip(transcript: speech.transcript)
            }
            if let hint {
                Text(hint)
                    .font(LucakuTypography.caption1)
                    .foregroundStyle(LucakuColor.textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: LucakuSpacing.sp2) {
                HStack(spacing: LucakuSpacing.sp2) {
                    TextField(flow.inputPlaceholder, text: $input, axis: .vertical)
                        .font(LucakuTypography.body)
                        .foregroundStyle(LucakuColor.textPrimary)
                        .lineLimit(1...3)
                        .focused($inputFocused)
                        .submitLabel(.send)
                        .onSubmit { send() }
                    micButton
                }
                .padding(.leading, LucakuSpacing.sp4)
                .padding(.trailing, 4)
                .frame(minHeight: 46)
                .background(Capsule().fill(LucakuColor.fill))
                .overlay(Capsule().strokeBorder(LucakuColor.border, lineWidth: 1))

                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(LucakuColor.onPrimaryFill)
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(LucakuColor.primaryFill))
                        .opacity(inputIsEmpty ? 0.4 : 1)
                }
                .buttonStyle(.plain)
                .disabled(inputIsEmpty)
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, LucakuSpacing.sp4)
        .padding(.top, LucakuSpacing.sp2)
        .padding(.bottom, LucakuSpacing.sp2)
        .background(LucakuColor.bg)
        .onChange(of: speech.transcript) { _, newValue in
            if speech.isListening { input = newValue }
        }
        .onChange(of: speech.isListening) { _, listening in
            // Saying "I'm done" and stopping the mic sends it straight away.
            if !listening, OnboardingChatFlow.isDonePhrase(input) { send() }
        }
    }

    private var micButton: some View {
        Button {
            Task {
                if speech.isListening {
                    speech.stopListening()
                } else {
                    speech.stopSpeaking()
                    speech.transcript = ""
                    do {
                        try await speech.startListening(languageCode: flow.vm.speechLanguage)
                    } catch {
                        listenError = error.localizedDescription
                    }
                }
            }
        } label: {
            Image(systemName: speech.isListening ? "stop.fill" : "mic")
                .font(.system(size: speech.isListening ? 13 : 16, weight: .semibold))
                .foregroundStyle(speech.isListening ? Color.white : LucakuColor.icon)
                .frame(width: 36, height: 36)
                .background(Circle().fill(speech.isListening ? LucakuColor.destructive : LucakuColor.iconTile))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(speech.isListening ? "Stop listening" : "Answer by speaking")
    }

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if speech.isListening { speech.stopListening() }
        LucakuHaptics.tap()
        input = ""
        speech.transcript = ""
        Task { await flow.submit(text) }
    }

    /// Puts back text that never reached the server, unless the customer has
    /// already started typing something else -- their new words win.
    private func restoreUnsentText(_ text: String?) {
        guard let text, !text.isEmpty else { return }
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            input = text
        }
        flow.unsentText = nil
    }
}

// MARK: - Chat flow

/// The conversation: messages, the one pending interactive card (`prompt`),
/// and the glue between the customer's choices and `OnboardingViewModel`.
@MainActor
final class OnboardingChatFlow: ObservableObject {
    struct Message: Identifiable, Equatable, Codable {
        enum Role: String, Codable { case lucaku, user }
        var id = UUID()
        let role: Role
        let text: String
    }

    enum Prompt: String, Equatable, Codable {
        case none
        case start
        case understood
        case suggestions
        case categories
        case detail
        case time
        case length
        case style
        case voice
        case summary
        case starting
    }

    enum Voice: String, CaseIterable, Identifiable {
        case valentina, andres
        var id: String { rawValue }
        var name: String { self == .valentina ? "Valentina" : "Andrés" }
        var blurb: String { self == .valentina ? "Warm, calm female voice" : "Clear, steady male voice" }
    }

    let vm: OnboardingViewModel
    var tokenProvider: () -> String? = { nil }

    @Published private(set) var messages: [Message] = []
    /// Saved on every change, not only when a message is appended.
    ///
    /// The flow sets this to `.none` while it works and back afterwards, so a
    /// transcript saved on the last `say()` always recorded `.none` — the
    /// conversation came back correctly and the buttons under it did not.
    /// Only visible by closing the app and reopening it.
    @Published private(set) var prompt: Prompt = .none { didSet { saveChat() } }
    @Published private(set) var isTyping = false
    @Published private(set) var isRunningStart = false
    @Published private(set) var editingAllTopics = false
    @Published var selectedVoice: Voice = .valentina

    // Suggestions (2.4 / 2.5)
    @Published private(set) var suggestionChoices: [String] = []
    @Published private(set) var selectedSuggestions: Set<String> = []

    /// Text the customer typed that did not reach the server.
    ///
    /// The composer clears optimistically on send, which is right -- waiting
    /// on a round trip before the field empties feels broken. What was wrong
    /// is that a failed send cleared it anyway, so the one moment someone had
    /// actually invested effort was the moment their words were thrown away
    /// and they had to retype from memory. The view puts this back in the
    /// field and clears it again once read.
    @Published var unsentText: String?

    // Guide me (2.6-2.8)
    @Published private(set) var selectedCategoryIds: Set<String> = []
    /// "e.g. Millonarios, inflation, F1" — the first example comes from the
    /// listener's own place so the hint is something they could actually ask
    /// for, rather than a Colombian club shown to someone in Madrid.
    static var inputExample: String {
        let place = OnboardingPlace.current
        let local = place.sports.first ?? place.cities.first ?? "your team"
        return String(localized: "e.g. \(local), inflation, F1")
    }

    @Published private(set) var categoryQueue: [OnboardingCategories.Spec] = []
    @Published private(set) var currentCategory: OnboardingCategories.Spec?
    @Published private(set) var categoryNumber = 0
    @Published private(set) var categoryTotal = 0
    @Published private(set) var detailChoices: [String] = []
    @Published private(set) var selectedDetails: Set<String> = []
    @Published private(set) var addedInCurrentCategory = 0

    /// Everything needed to put the customer back in the conversation they
    /// left, rather than at the start of a new one.
    ///
    /// Onboarding is the only place in the app you can be *inside* rather
    /// than *on* a screen, and the server only records which of the four
    /// steps you reached. The whole guided walk through the categories —
    /// which one you are on, which chips you have seen, what was already
    /// said — lives in this object and used to die with the process. Close
    /// the app halfway through Details and you came back to "What do you
    /// want to follow?", with the work still on your account but gone from
    /// the screen.
    private struct SavedChat: Codable {
        var messages: [Message]
        var prompt: Prompt
        var categoryQueueIDs: [String]
        var currentCategoryID: String?
        var categoryNumber: Int
        var categoryTotal: Int
        var detailChoices: [String]
        var detailOffset: Int
        var detailChipsCollapsed: Bool
        var addedInCurrentCategory: Int
        var suggestionChoices: [String]
        var suggestionOffset: Int
        var selectedCategoryIds: [String]
        /// The server step the chat belonged to. If the server has since
        /// moved on, the transcript is stale and is thrown away rather than
        /// replayed over a different part of the flow.
        var step: String
    }

    private var savedChatKey: String? {
        let id = vm.customerKey
        return id.isEmpty ? nil : "lucaku.onboarding.chat.\(id)"
    }

    /// Writes the conversation after every turn. UserDefaults rather than a
    /// file: it is small, it is per-device, and losing it costs one replay of
    /// a conversation rather than any customer data — the topics themselves
    /// live on the server.
    private func saveChat() {
        guard let key = savedChatKey, !messages.isEmpty else { return }
        let saved = SavedChat(
            messages: messages, prompt: prompt,
            categoryQueueIDs: categoryQueue.map(\.id),
            currentCategoryID: currentCategory?.id,
            categoryNumber: categoryNumber, categoryTotal: categoryTotal,
            detailChoices: detailChoices, detailOffset: detailOffset,
            detailChipsCollapsed: detailChipsCollapsed,
            addedInCurrentCategory: addedInCurrentCategory,
            suggestionChoices: suggestionChoices, suggestionOffset: suggestionOffset,
            selectedCategoryIds: Array(selectedCategoryIds),
            step: vm.step.rawValue
        )
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// What came back, so `begin()` knows whether it still has a question to
    /// ask.
    struct Restored {
        /// The conversation is on screen again.
        var history = false
        /// It was left in the middle of the step the server still reports, so
        /// the card that was showing is showing again and nothing needs
        /// saying.
        var atTheSamePoint = false
    }

    /// Puts the conversation back.
    ///
    /// The messages come back whatever step the server reports. An earlier
    /// version threw the whole transcript away when the step had moved on,
    /// which is exactly when a person most wants to see it: finish picking
    /// topics, reach the delivery question, close the app, and everything
    /// you had just done was gone. The step only decides whether the
    /// *pending card* can be restored with it — a card belonging to an
    /// earlier step would be answering a question the server has moved past.
    private func restoreChat() -> Restored {
        guard let key = savedChatKey,
              let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode(SavedChat.self, from: data),
              !saved.messages.isEmpty
        else { return Restored() }

        let byID = Dictionary(uniqueKeysWithValues: OnboardingCategories.all.map { ($0.id, $0) })
        messages = saved.messages
        categoryQueue = saved.categoryQueueIDs.compactMap { byID[$0] }
        currentCategory = saved.currentCategoryID.flatMap { byID[$0] }
        categoryNumber = saved.categoryNumber
        categoryTotal = saved.categoryTotal
        detailChoices = saved.detailChoices
        detailOffset = saved.detailOffset
        detailChipsCollapsed = saved.detailChipsCollapsed
        addedInCurrentCategory = saved.addedInCurrentCategory
        suggestionChoices = saved.suggestionChoices
        suggestionOffset = saved.suggestionOffset
        selectedCategoryIds = Set(saved.selectedCategoryIds)
        // A prompt that needs a category it no longer has would render an
        // empty card, so fall back to the topics question in that case.
        guard saved.step == vm.step.rawValue else {
            // History only: the caller asks the current step's question
            // underneath it, so the conversation reads as one continuous
            // thread rather than restarting.
            return Restored(history: true, atTheSamePoint: false)
        }
        prompt = (saved.prompt == .detail && currentCategory == nil) ? .start : saved.prompt
        return Restored(history: true, atTheSamePoint: true)
    }

    func forgetSavedChat() {
        guard let key = savedChatKey else { return }
        UserDefaults.standard.removeObject(forKey: key)
    }

    private var started = false
    private var confirmedTopicIDs: Set<String> = []
    private var returnToSummary = false
    private var suggestionOffset = 0
    private var detailOffset = 0
    /// Set once the customer types their own topic in a category, so the
    /// twelve-chip grid stops re-presenting itself under every reply. Someone
    /// who is typing has said what they want; shoving the suggestions back in
    /// front of them after each word is the single messiest moment in the
    /// flow. The ideas stay one tap away.
    @Published private(set) var detailChipsCollapsed = false
    private var addedThisRound: [String] = []
    private var announcedDone = false
    private var bag = Set<AnyCancellable>()

    init(onFinished: @escaping () -> Void) {
        vm = OnboardingViewModel(onFinished: onFinished)
        vm.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &bag)
    }

    // MARK: Derived

    var statusLine: String {
        // String, not Text, so each one has to be localized explicitly --
        // a plain literal here would stay English.
        if isTyping { return String(localized: "Typing…") }
        if prompt == .starting || isRunningStart { return String(localized: "Setting up your first episode…") }
        return String(localized: "Your news assistant")
    }

    /// 0 Topics, 1 Details, 2 Delivery, 3 Style.
    var progressIndex: Int {
        switch prompt {
        case .none, .start, .understood, .categories: return 0
        case .suggestions, .detail: return 1
        case .time, .length: return 2
        case .style, .voice, .summary, .starting: return 3
        }
    }

    /// A line above the composer, only where it says something the
    /// placeholder and the buttons do not.
    ///
    /// It used to repeat them. On the first screen it read "Type it, or tap
    /// the mic and say it" above a field whose placeholder was already an
    /// example, under a bubble that had just said the same sentence — three
    /// times, one screen.
    var inputHint: String? {
        switch prompt {
        case .time: return String(localized: "Or type a time, like 6:45 am")
        default: return nil
        }
    }

    var inputPlaceholder: String {
        switch prompt {
        case .start, .understood, .suggestions, .summary: return Self.inputExample
        case .detail:
            if let example = currentCategory?.example { return String(localized: "Add your own, like \(example)") }
            return String(localized: "Message Lucaku")
        default: return String(localized: "Message Lucaku")
        }
    }

    var topicsToConfirm: [AddedTopic] {
        editingAllTopics ? vm.addedTopics : vm.addedTopics.filter { !confirmedTopicIDs.contains($0.id) }
    }

    var suggestionSubtitle: String {
        let labels = vm.addedTopics.suffix(3).map(\.label)
        return labels.isEmpty ? "Tap to pick." : "Based on \(joined(labels)). Tap to pick."
    }

    var nextCategoryTitle: String {
        if let next = categoryQueue.first { return String(localized: "Next: \(next.displayLabel)") }
        return "I'm done with details"
    }

    /// Whether this category still has ideas the card is not already showing.
    /// Drives whether "More ideas" is offered at all.
    var hasMoreDetailIdeas: Bool {
        currentCategory?.hasMore(after: detailOffset) ?? false
    }

    var hasTopics: Bool { vm.activeRequestCount > 0 || !vm.addedTopics.isEmpty }

    var summaryTopics: String {
        let labels = vm.addedTopics.map(\.label)
        if labels.isEmpty { return "\(vm.activeRequestCount) topics" }
        let shown = labels.prefix(5).joined(separator: ", ")
        return labels.count > 5 ? "\(shown) +\(labels.count - 5) more" : shown
    }

    var deliveryTimeText: String { Self.timeFormatter.string(from: vm.deliveryTime) }

    var lengthText: String {
        // "Up to", not a flat number. The field is maxLengthMinutes -- a
        // ceiling -- and showing it as "10 min" promises ten minutes of
        // episode. On a quiet day the pipeline has two minutes of material,
        // so Profile ended up reading "Length: 10 min" directly above a card
        // stamped "2 min", which looks like the app failed rather than like
        // the news was thin.
        vm.maxLengthMinutes.map { "Up to \($0) min" } ?? "As long as it needs"
    }

    var styleName: String { Self.styleName(vm.narrationStyle) }

    static func styleName(_ style: NarrationStyle) -> String {
        switch style {
        case .news: return "Straight news"
        case .story: return "Story"
        case .casual: return "Conversational"
        case .dialogue: return "Two hosts"
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        return f
    }()

    static func isDonePhrase(_ raw: String) -> Bool {
        let t = raw.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        return ["i'm done", "im done", "i am done", "done", "that's all", "thats all", "that's it", "all done",
                "i'm done with topics", "i'm done adding topics"].contains(t)
    }

    // MARK: Chat primitives

    /// Lucaku says something. The argument is a `String.LocalizationValue`,
    /// not a `String`, which is what makes this whole conversation
    /// translatable without touching its ~57 call sites.
    ///
    /// Swift turns an interpolated localization value into a format key at
    /// compile time: `say("Added \(label).")` looks up `"Added %@."` and
    /// substitutes afterwards. Had this stayed `String`, interpolation would
    /// have produced a finished English sentence with nothing left to
    /// translate -- which is exactly why the onboarding chat had no Spanish
    /// in it while the rest of the product did.
    ///
    /// Use `say(raw:)` for text that is already in the right language,
    /// such as a message the backend localized and sent us.
    private func say(_ key: String.LocalizationValue, delay: Double = 0.7) async {
        await say(raw: String(localized: key), delay: delay)
    }

    private func say(raw text: String, delay: Double = 0.7) async {
        isTyping = true
        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        isTyping = false
        messages.append(Message(role: .lucaku, text: text))
        saveChat()
    }

    /// A bubble on the customer's side that the app put there -- tapping a
    /// chip, confirming a summary. Localized, because the app wrote it.
    private func userSays(_ key: String.LocalizationValue) {
        userSays(raw: String(localized: key))
    }

    /// The customer's own words. Never localized: they are already in
    /// whatever language the customer typed.
    private func userSays(raw text: String) {
        messages.append(Message(role: .user, text: text))
        saveChat()
    }

    /// Surfaces a pending view-model error as a Lucaku bubble (the backend
    /// often asks for something more specific, which is part of the chat).
    @discardableResult
    private func flushError() async -> Bool {
        guard let message = vm.errorMessage else { return false }
        vm.errorMessage = nil

        // One cause, one bubble. A step that makes several calls — adding a
        // chip, then a "Top X stories" request per remaining category —
        // fails all of them the same way when the backend is down, and this
        // used to say the identical sentence once per failure. The customer
        // reads a stutter and assumes several different things went wrong.
        if messages.last?.role == .lucaku, messages.last?.text == message {
            return true
        }

        await say(raw: message, delay: 0.3)
        return true
    }

    // MARK: Start / resume

    func begin() async {
        guard !started, let token = tokenProvider() else { return }
        started = true
        await vm.load(token: token)
        guard vm.loadState == .loaded else { started = false; return }

        // Back into the conversation they left, before any of the scripted
        // openings below run. Someone who is in onboarding at all is
        // mid-flow: a finished customer lands on Home. So the right thing to
        // show them is the chat as they left it, not a summary of it and not
        // the beginning of a new one.
        let restored = restoreChat()
        if restored.atTheSamePoint {
            // The card that was on screen is rendered from the state just
            // restored; nothing needs to be said again.
            return
        }
        // With history on screen, "Welcome back" is wrong — they never left
        // as far as the conversation is concerned.
        let resuming = restored.history

        switch vm.step {
        case .consent:
            // No consent message and no "I understand" gate. Consent is
            // obtained at account creation — the sign-up screen states "By
            // creating an account you agree to the Terms and Privacy Policy.
            // Your topics are never sold or shared." Repeating it here as the
            // first thing a new customer reads opened the product with a legal
            // disclaimer instead of a reason to use it.
            //
            // The server-side record is still written (acceptConsent below),
            // because the backend gates the step on it — it just happens
            // without a screen. Nothing about what is stored or disclosed
            // changes; only where the customer is asked.
            await greet()
            await recordConsentSilently()
        case .interests, .requests:
            // Someone coming back mid-onboarding already follows things. The
            // cold open used to run anyway: "Let's set up your daily news
            // together" and "What do you want to follow?", under a button
            // offering to finish. The button was right -- the account really
            // did have topics -- and the conversation above it was pretending
            // otherwise, which is what made the screen look broken.
            if resuming {
                await askTopics()
            } else if vm.activeRequestCount > 0 {
                await resumeTopics()
            } else {
                await greet()
                await askTopics()
            }
        case .delivery:
            await say(resuming ? "Now, when do you want it ready each day?"
                               : "Welcome back. When do you want it ready each day?")
            prompt = .time
        case .sound:
            await say(resuming ? "And how should it sound and read?"
                               : "Welcome back. And how should it sound and read?")
            prompt = .style
        case .confirm, .notifications, .tour, .done:
            prompt = .starting
        }
    }

    private func greet() async {
        let first = vm.nombre.split(separator: " ").first.map(String.init) ?? ""
        let hello = first.isEmpty ? String(localized: "Hi!") : String(localized: "Hi \(first)!")
        await say("\(hello) I'm Lucaku. Let's set up your daily news together. It takes about a minute.")
    }

    /// The opening for someone who already follows something.
    private func resumeTopics() async {
        let first = vm.nombre.split(separator: " ").first.map(String.init) ?? ""
        let hello = first.isEmpty ? String(localized: "Welcome back!") : String(localized: "Welcome back, \(first)!")
        let count = vm.activeRequestCount
        let topics = count == 1 ? "1 topic" : "\(count) topics"
        await say("\(hello) You already follow \(topics).")
        await say("Add anything else you want to hear about, or tap I'm done with topics.")
        prompt = .start
    }

    private func askTopics() async {
        await say("What do you want to follow? Type it, or tap the mic and say it. A team, a company, a city, a person, a market, a league \u{2014} anything you would want someone to keep an eye on for you.")
        await say("Not sure? Tap Guide me and I'll walk you through it.", delay: 0.5)
        prompt = .start
    }

    /// Record consent without showing anything.
    ///
    /// The backend will not advance past `.consent` until this is posted, so
    /// it still runs — it simply is not a conversation turn any more. If it
    /// fails we continue to the topics question regardless: a customer must
    /// never be stranded on a blank screen over a record-keeping call, and
    /// `vm.load` re-evaluates the step on the next launch anyway.
    private func recordConsentSilently() async {
        if let token = tokenProvider() {
            await vm.acceptConsent(token: token)
            _ = await flushError()
        }
        await askTopics()
    }

    // MARK: Free text from the input bar

    func submit(_ text: String) async {
        guard prompt != .none, !isTyping else { return }

        if Self.isDonePhrase(text) {
            switch prompt {
            case .start, .understood, .suggestions, .detail:
                await done(userText: text)
            default:
                await hint(text)
            }
            return
        }

        switch prompt {
        case .start, .understood, .suggestions, .detail:
            await addTopics(from: text)
        case .time:
            await timeTyped(text)
        case .length:
            await lengthTyped(text)
        default:
            await hint(text)
        }
    }

    private func hint(_ text: String) async {
        let saved = prompt
        if await addTopicAside(text, returningTo: saved) { return }
        prompt = .none
        userSays(raw: text)
        await say("Tap one of the options above to continue.", delay: 0.4)
        prompt = saved
    }

    /// Adds a topic from anywhere in the flow, then puts the customer back
    /// where they were.
    ///
    /// Onboarding asks one thing at a time, and until now the composer only
    /// understood whatever that one thing was. Typing "I also want to add F1"
    /// at the delivery step was answered with "I didn't catch the time" — the
    /// app has a text box and a conversation's manners, and it was refusing
    /// a perfectly clear sentence because it had arrived on the wrong screen.
    /// Remembering a topic three questions later is normal; being told off
    /// for it is not.
    ///
    /// The raw sentence goes to the model with no label of our own, so
    /// `structure_request` pulls the topic out of it — "I also want to add
    /// F1" is stored and shown as F1.
    ///
    /// Returns false only when this did not look like a topic at all, so the
    /// caller can fall back to its own answer. A topic the backend refused
    /// still counts as handled: the refusal has already been shown, and
    /// falling through would post the customer's sentence a second time and
    /// follow it with "I didn't catch the time" — two errors for one
    /// message, which is how the first version of this read.
    @discardableResult
    private func addTopicAside(_ text: String, returningTo saved: Prompt) async -> Bool {
        guard let token = tokenProvider(), looksLikeATopic(text) else { return false }
        prompt = .none
        userSays(raw: text)
        guard await vm.addRequest(text: text, token: token) else {
            await flushError()
            await reask(saved)
            return true
        }
        let label = vm.addedTopics.last?.label ?? text
        await say("Added \(label).", delay: 0.4)
        await reask(saved)
        return true
    }

    /// Anything with letters in it that is not an attempt at the answer the
    /// step is waiting for. "6 45" at the time step is a time typed badly,
    /// not a topic, and is left to the step to complain about.
    ///
    /// The first version of this asked whether the text contained a digit,
    /// which classified "I also want to add F1" as a mistyped time — the
    /// exact sentence it was written to rescue. A time has *standalone*
    /// numbers; "F1" has one welded to a letter. So the test is a numeric
    /// word, in a short phrase.
    ///
    /// It still mistakes "Formula 1" at the time step for a time, which
    /// costs one "I didn't catch the time" and a retype. Worth it to keep
    /// "6 45" from being filed as a topic.
    private func looksLikeATopic(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 5, trimmed.rangeOfCharacter(from: .letters) != nil else { return false }
        guard prompt == .time || prompt == .length else { return true }

        let words = trimmed.split { $0 == " " || $0 == "," }
        let numericWord = words.contains { word in
            let core = word.filter { !":.".contains($0) }
            return !core.isEmpty && core.allSatisfy(\.isNumber)
        }
        // Spelled-out times are here too. parseTime cannot read "seven
        // thirty" either, but a wrong time hint is recoverable and a standing
        // request called "seven thirty" is junk on the customer's account.
        let clock: Set<String> = [
            "am", "pm", "a.m.", "p.m.", "morning", "evening", "night", "noon", "midnight",
            "o'clock", "oclock", "thirty", "fifteen", "forty-five", "quarter", "half",
            "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
            "ten", "eleven", "twelve",
        ]
        let lowerWords = words.map { $0.lowercased() }
        let clockWord = lowerWords.contains { clock.contains($0) }
        let short = words.count <= 4
        return !(short && (numericWord || clockWord))
    }

    /// Re-asks whatever question was on screen, so the customer is not left
    /// looking at an answer to a different one.
    private func reask(_ saved: Prompt) async {
        switch saved {
        case .time: await say("And when do you want it ready each day?", delay: 0.5)
        case .length: await say("And how long should it be?", delay: 0.5)
        case .style: await say("And how should it read?", delay: 0.5)
        case .voice: await say("And which voice?", delay: 0.5)
        case .categories: await say("Pick the categories you want, or keep typing.", delay: 0.5)
        default: break
        }
        prompt = saved
    }

    // MARK: Topics (2.1, 2.3-2.5)

    private static let genericTopics: Set<String> = [
        "sports", "sport", "news", "politics", "world", "economy", "business", "technology", "tech",
        "science", "health", "climate", "culture", "entertainment", "lifestyle", "travel", "finance",
        "music", "football", "soccer", "movies", "money",
    ]

    private func splitTopics(_ text: String) -> [String] {
        var normalized = text.replacingOccurrences(of: "\n", with: ",")
            .replacingOccurrences(of: ";", with: ",")
        normalized = normalized.replacingOccurrences(of: " and ", with: ",", options: .caseInsensitive)
        return normalized.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Turns a tapped chip or a typed word into a request the AI Platform
    /// can structure.
    ///
    /// This used to send anything five characters or longer through
    /// untouched, and only wrap the short ones. Five was never about
    /// language — it is the backend's minimum length — so "Savings",
    /// "Bogota", "Taxes" and "Oceans" all went to the model as bare nouns
    /// with no indication that news was wanted, and came back rejected as
    /// too vague to research. The guided path was generating its own
    /// rejections.
    ///
    /// Every topic is phrased as a request now, and the category comes along
    /// when there is one: "Bogota" inside Local news asks for local news
    /// about Bogota, which is what the person tapping it meant.
    private func request(forTopic topic: String, in category: String? = nil) -> String {
        guard let category, !category.isEmpty else { return "Latest news about \(topic)" }
        // Two traps in the obvious version. A category whose own name ends in
        // "news" produces "latest local news news about Seattle", and
        // lowercasing the whole label turns "Technology & AI" into "ai".
        // Strip the redundant word, then lower only the first character.
        let trimmed = category
            .split(separator: " ")
            .filter { $0.lowercased() != "news" }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "Latest news about \(topic)" }
        let subject = trimmed.prefix(1).lowercased() + trimmed.dropFirst()
        return "Latest \(subject) news about \(topic)"
    }

    func addTopics(from text: String) async {
        guard let token = tokenProvider() else { return }
        let inDetail = prompt == .detail
        let saved = prompt
        prompt = .none
        userSays(raw: text)

        let parts = splitTopics(text)
        let generic = parts.filter { Self.genericTopics.contains($0.lowercased()) }
        let specific = parts.filter { !Self.genericTopics.contains($0.lowercased()) }

        if parts.isEmpty {
            await say("I didn't catch a topic there. Try a team, a company, a city or a person.", delay: 0.4)
            prompt = saved
            return
        }
        if let first = generic.first {
            await say("\(first.capitalized) is a big area. Which part of it? A team, a league, a person or a question, like “How is Arsenal doing?”")
            if specific.isEmpty { prompt = saved; return }
        }

        let category = inDetail ? currentCategory?.label : nil
        var added: [String] = []
        var failedTopics: [String] = []
        var failedWithMessage = false
        for topic in specific {
            // No label of our own: the model's extracted topic is used
            // instead. Typing "I want to know about millonarios fc" was
            // stored and listed under that whole sentence, in lower case;
            // what the customer means is Millonarios FC, and
            // structure_request already worked that out.
            if await vm.addRequest(text: request(forTopic: topic, in: category), category: category, token: token) {
                // Confirm it back in the model's words too, so "Added
                // Millonarios FC" does not read "Added I want to know about
                // millonarios fc".
                added.append(vm.addedTopics.last?.label ?? topic)
            } else {
                // The loop stops at the first failure, so everything after it
                // was never attempted. Both count as not saved.
                failedTopics.append(topic)
                failedTopics.append(contentsOf: specific.drop(while: { $0 != topic }).dropFirst())
                failedWithMessage = await flushError()
                break
            }
        }

        if added.isEmpty {
            if inDetail { detailChipsCollapsed = true }
            if failedWithMessage {
                // Their words go back in the field. Not for a rejection --
                // "I didn't catch a topic" means the text was understood and
                // found wanting, and handing it back would just look stuck.
                LucakuHaptics.failure()
                unsentText = text
            } else {
                await say("I didn't catch a topic there. Try a team, a company, a city or a person.", delay: 0.4)
            }
            prompt = saved == .understood && topicsToConfirm.isEmpty ? .start : saved
            return
        }
        // Some saved, some did not. Saying only "Added X" leaves the customer
        // believing Y went in too, and they find out days later by its absence.
        if !failedTopics.isEmpty {
            LucakuHaptics.failure()
            await say("\(joined(failedTopics)) did not save \u{2014} send it again and I'll retry.")
        } else {
            LucakuHaptics.success()
        }
        if inDetail {
            detailChipsCollapsed = true
            addedInCurrentCategory += added.count
            await say("Added \(joined(added)) to \(currentCategory?.displayLabel ?? String(localized: "your topics")). Anything else, or tap Next?")
            prompt = .detail
            return
        }
        await say("Here's what I understood. Did I get it right?")
        prompt = .understood
    }

    func removeTopic(_ topic: AddedTopic) async {
        guard let token = tokenProvider() else { return }
        await vm.removeTopic(id: topic.id, token: token)
        await flushError()
    }

    func confirmUnderstood() async {
        guard prompt == .understood else { return }
        let wasEditing = editingAllTopics
        let count = topicsToConfirm.count
        prompt = .none
        confirmedTopicIDs.formUnion(vm.addedTopics.map(\.id))
        editingAllTopics = false
        userSays(wasEditing ? "Done" : "Yes, that's right")
        if returnToSummary {
            await showSummary()
            return
        }
        await say(count == 1 ? "Great. I'll follow it every day." : "Great. I'll follow those every day.")
        suggestionOffset = 0
        addedThisRound = []
        selectedSuggestions = []
        refreshSuggestions()
        await say("Based on that, you might also like these. Pick any, ask for more, or tell me you're done.")
        prompt = .suggestions
    }

    func addOrChange() async {
        guard prompt == .understood else { return }
        prompt = .none
        userSays("I want to add or change something")
        await say("Sure. Tell me what to add or fix, by typing or with the mic.")
        prompt = .start
    }

    private static let defaultSuggestions = [
        "World Cup", "Champions League", "AI startups", "Amazon stock",
        "Formula 1", "Bitcoin", "Interest rates", "Climate change",
    ]

    private func refreshSuggestions() {
        var pool: [String] = []
        // Most recently added topics first, so the last topic's category leads.
        for topic in vm.addedTopics.reversed() {
            pool.append(contentsOf: OnboardingCategories.suggestions(for: topic.category ?? ""))
        }
        pool.append(contentsOf: Self.defaultSuggestions)
        let have = Set(vm.addedTopics.map { $0.label.lowercased() })
        var seen = Set<String>()
        let unique = pool.filter { item in
            let key = item.lowercased()
            if have.contains(key) || seen.contains(key) { return false }
            seen.insert(key)
            return true
        }
        guard !unique.isEmpty else { suggestionChoices = []; return }
        var picked: [String] = []
        for i in 0..<4 {
            let item = unique[(suggestionOffset + i) % unique.count]
            if !picked.contains(item) { picked.append(item) }
        }
        suggestionChoices = picked
        selectedSuggestions = selectedSuggestions.intersection(picked)
    }

    func toggleSuggestion(_ label: String) {
        LucakuHaptics.selection()
        if selectedSuggestions.contains(label) { selectedSuggestions.remove(label) } else { selectedSuggestions.insert(label) }
    }

    func addSelectedSuggestions() async {
        guard prompt == .suggestions, !selectedSuggestions.isEmpty, let token = tokenProvider() else { return }
        let labels = suggestionChoices.filter { selectedSuggestions.contains($0) }
        prompt = .none
        userSays(raw: joined(labels))
        var added: [String] = []
        var failed: [String] = []
        for label in labels {
            if await vm.addRequest(text: request(forTopic: label), label: label, token: token) {
                added.append(label)
            } else {
                // Everything after the first failure fails the same way, so
                // the rest are recorded as failed rather than retried here --
                // flushError's one-bubble rule means re-trying would only
                // produce silence and lose the labels.
                failed.append(label)
                _ = await flushError()
                failed.append(contentsOf: labels.drop(while: { $0 != label }).dropFirst())
                break
            }
        }
        // Only the saved ones leave the selection. A tap that did not reach
        // the server used to be cleared along with the rest, so the chips
        // came back unselected and the customer's choice was simply gone --
        // then the flow ended on "I need at least one topic" after they had
        // picked three. What stays selected is what they can retry.
        selectedSuggestions = Set(failed)
        if !added.isEmpty {
            confirmedTopicIDs.formUnion(vm.addedTopics.map(\.id))
            suggestionOffset += 4
            refreshSuggestions()
            LucakuHaptics.success()
            await say("Added \(joined(added)). Here are a few more, or tap I'm done.")
        }
        if !failed.isEmpty {
            LucakuHaptics.failure()
            await say(added.isEmpty
                      ? "I could not save \(joined(failed)) just now. They are still selected \u{2014} tap Add selected to try again."
                      : "\(joined(failed)) did not save. Still selected, so you can try again.")
        }
        prompt = .suggestions
    }

    func suggestMore() async {
        guard prompt == .suggestions else { return }
        prompt = .none
        userSays("Suggest more")
        suggestionOffset += 4
        refreshSuggestions()
        await say("Here are a few more, or tap I'm done.")
        prompt = .suggestions
    }

    /// Ends the topic phase. `userText` nil means no user bubble (the guided
    /// path ran out of categories).
    func done(userText: String? = "I'm done") async {
        guard let token = tokenProvider() else { return }
        let saved = prompt
        prompt = .none
        if let userText { userSays(raw: userText) }
        if vm.activeRequestCount < 1 {
            // Distinguish "you have not picked anything" from "you picked
            // things and none of them saved". The second used to produce the
            // first's wording, which tells someone who just tapped three
            // chips that they tapped nothing.
            if !selectedSuggestions.isEmpty {
                LucakuHaptics.failure()
                await say("I still have not managed to save \(joined(Array(selectedSuggestions))). Tap Add selected to try again \u{2014} I need one topic saved before we go on.")
                prompt = .suggestions
                return
            }
            await say("I need at least one topic to build your first episode. What do you want to follow?")
            prompt = .start
            return
        }
        confirmedTopicIDs.formUnion(vm.addedTopics.map(\.id))
        editingAllTopics = false
        if returnToSummary {
            await showSummary()
            return
        }
        if vm.step == .interests || vm.step == .requests {
            await vm.continueFromRequests(token: token)
            if await flushError() { prompt = saved == .none ? .start : saved; return }
        }
        await say("Perfect. Now let's set up your daily episode.")
        await say("When do you want it ready each day?")
        prompt = .time
    }

    // MARK: Guide me (2.6-2.8)

    func guideMe() async {
        guard prompt == .start else { return }
        prompt = .none
        userSays("Guide me")
        await say("No problem. These are the main news categories.")
        await say("Pick the ones you like. Next we'll get more specific.")
        prompt = .categories
    }

    func toggleCategory(_ id: String) {
        if selectedCategoryIds.contains(id) { selectedCategoryIds.remove(id) } else { selectedCategoryIds.insert(id) }
    }

    func confirmCategories() async {
        guard prompt == .categories, let token = tokenProvider() else { return }
        let chosen = OnboardingCategories.all.filter { selectedCategoryIds.contains($0.id) }
        guard !chosen.isEmpty else { return }
        prompt = .none
        userSays(raw: chosen.map(\.label).joined(separator: ", "))

        // Only ids the backend knows are sent (it has no Lifestyle & travel).
        let known = Set(vm.interestOptions.map(\.id))
        let backendIds = Set(chosen.map(\.id)).intersection(known)
        if vm.step == .interests, !backendIds.isEmpty {
            vm.selectedInterests = backendIds
            await vm.continueFromInterests(token: token)
            if await flushError() { prompt = .categories; return }
        }

        categoryQueue = chosen
        categoryTotal = chosen.count
        categoryNumber = 0
        await say("Thanks for adding \(joined(chosen.map(\.label))).")
        await say("Now let's make it as detailed as you want.")
        await nextCategory()
    }

    private func nextCategory() async {
        addedInCurrentCategory = 0
        selectedDetails = []
        detailOffset = 0
        detailChipsCollapsed = false
        guard !categoryQueue.isEmpty else {
            currentCategory = nil
            await done(userText: nil)
            return
        }
        let category = categoryQueue.removeFirst()
        currentCategory = category
        categoryNumber += 1
        detailChoices = category.page(offset: 0)
        await say("For \(category.displayLabel), for example: \(category.example). Tap what you want, or type your own.")
        prompt = .detail
    }

    /// Brings the suggestions back after they were collapsed.
    func showDetailIdeas() {
        detailChipsCollapsed = false
    }

    func toggleDetail(_ label: String) {
        if selectedDetails.contains(label) { selectedDetails.remove(label) } else { selectedDetails.insert(label) }
    }

    func moreDetailIdeas() async {
        guard prompt == .detail, let category = currentCategory else { return }
        guard category.hasMore(after: detailOffset) else { return }
        prompt = .none
        userSays("More ideas")
        detailOffset += OnboardingCategories.pageSize

        // Appended, not swapped. Two reasons, both bugs before this.
        //
        // The card used to be replaced wholesale, so anything already tapped
        // on the previous page vanished from `detailChoices` — and
        // addSelectedDetails only ever submits chips still in
        // `detailChoices`. Tapping "New York", then "More ideas", silently
        // dropped New York. Nothing told the customer.
        //
        // And "Here are a few more" is a promise about the card. Growing it
        // keeps that promise literally: the earlier ideas stay where they
        // were and the new ones arrive underneath.
        let existing = Set(detailChoices)
        detailChoices += category.page(offset: detailOffset).filter { !existing.contains($0) }

        await say("Here are a few more.", delay: 0.4)
        prompt = .detail
    }

    /// Adds the chips currently toggled on in this category. Returns false if
    /// the backend refused one with a message (already shown in the chat).
    private func addSelectedDetails(token: String, category: OnboardingCategories.Spec) async {
        let labels = detailChoices.filter { selectedDetails.contains($0) }
        for label in labels {
            if await vm.addRequest(text: request(forTopic: label, in: category.label), label: label, category: category.label, token: token) {
                addedInCurrentCategory += 1
            } else if await flushError() {
                break
            }
        }
        selectedDetails = []
    }

    func nextCategoryTapped() async {
        guard prompt == .detail, let category = currentCategory, let token = tokenProvider() else { return }
        let chosen = detailChoices.filter { selectedDetails.contains($0) }
        prompt = .none
        if !chosen.isEmpty { userSays(raw: joined(chosen)) }
        await addSelectedDetails(token: token, category: category)
        if addedInCurrentCategory == 0 {
            if await vm.addRequest(text: "Top \(category.label) stories", label: "Top \(category.label) stories", category: category.label, token: token) {
                await say("Okay, I'll cover the top \(category.displayLabel) stories.", delay: 0.5)
            } else {
                await flushError()
            }
        }
        await nextCategory()
    }

    func skipRestOfDetails() async {
        guard prompt == .detail, let category = currentCategory, let token = tokenProvider() else { return }
        prompt = .none
        userSays("I'm done, skip the rest")
        await addSelectedDetails(token: token, category: category)

        var toCover = [String]()
        if addedInCurrentCategory == 0 { toCover.append(category.displayLabel) }
        toCover.append(contentsOf: categoryQueue.map(\.displayLabel))

        // Each add is checked. This loop used to discard the result with
        // `_ =`, and then announce "Okay, I'll cover the top stories for
        // Local news, World and Personal finance" whether or not a single one
        // had been saved. When they all failed, the very next line was "I
        // need at least one topic to build your first episode" — the app
        // promising and then disowning the promise, one bubble apart.
        var covered: [String] = []
        var failed: [String] = []
        for label in toCover {
            if await vm.addRequest(text: "Top \(label) stories", label: "Top \(label) stories",
                                   category: label, token: token) {
                covered.append(label)
            } else {
                failed.append(label)
            }
        }
        await flushError()

        if !covered.isEmpty { await say("Okay, I'll cover the top stories for \(joined(covered)).", delay: 0.5) }
        if !failed.isEmpty { await say("I couldn't save \(joined(failed)) just now.", delay: 0.4) }

        guard addedInCurrentCategory > 0 || !covered.isEmpty else {
            // Nothing was saved at all. Carrying on from here walks straight
            // into "I need at least one topic", which is true but reads as a
            // contradiction when the cause is that this step just failed.
            // Stay on the card instead, so the same tap can be tried again.
            await say("Tap it again when you're ready and I'll retry.", delay: 0.4)
            prompt = .detail
            return
        }

        categoryQueue = []
        await nextCategory()
    }

    // MARK: Delivery (2.9)

    func chooseTime(_ label: String, hour: Int, minute: Int) async {
        LucakuHaptics.selection()
        guard prompt == .time else { return }
        prompt = .none
        userSays(raw: label)
        setDeliveryTime(hour: hour, minute: minute)
        await askLength()
    }

    private func timeTyped(_ text: String) async {
        if Self.parseTime(text) == nil, await addTopicAside(text, returningTo: .time) { return }
        prompt = .none
        userSays(raw: text)
        guard let (hour, minute) = Self.parseTime(text) else {
            await say("I didn't catch the time. Try something like 6:45 am, or tap an option.", delay: 0.4)
            prompt = .time
            return
        }
        setDeliveryTime(hour: hour, minute: minute)
        await askLength()
    }

    private func setDeliveryTime(hour: Int, minute: Int) {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = hour
        components.minute = minute
        vm.deliveryTime = Calendar.current.date(from: components) ?? vm.deliveryTime
    }

    private func askLength() async {
        await say("Got it. How long should your episode be at most? Some days have more news than others, so this is a ceiling, not a target.")
        prompt = .length
    }

    func chooseLength(_ minutes: Int?, label: String) async {
        LucakuHaptics.selection()
        guard prompt == .length else { return }
        prompt = .none
        userSays(raw: label)
        vm.maxLengthMinutes = minutes
        await askStyle()
    }

    private func lengthTyped(_ text: String) async {
        let digits0 = text.filter(\.isNumber)
        if Int(digits0).map({ !(1...60).contains($0) }) ?? true,
           await addTopicAside(text, returningTo: .length) { return }
        prompt = .none
        userSays(raw: text)
        let digits = text.filter(\.isNumber)
        guard let minutes = Int(digits), (1...60).contains(minutes) else {
            await say("Tap one of the options above to continue.", delay: 0.4)
            prompt = .length
            return
        }
        vm.maxLengthMinutes = minutes
        await askStyle()
    }

    static func parseTime(_ raw: String) -> (Int, Int)? {
        var s = raw.lowercased()
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: " ", with: "")
        var isPM: Bool?
        if s.hasSuffix("am") { isPM = false; s.removeLast(2) } else if s.hasSuffix("pm") { isPM = true; s.removeLast(2) }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 2, let hourValue = Int(parts[0]) else { return nil }
        let minute = parts.count == 2 ? Int(parts[1]) : 0
        guard let minute, (0..<60).contains(minute) else { return nil }
        var hour = hourValue
        if let isPM {
            guard (1...12).contains(hourValue) else { return nil }
            hour = hourValue % 12 + (isPM ? 12 : 0)
        }
        guard (0..<24).contains(hour) else { return nil }
        return (hour, minute)
    }

    // MARK: Style and voice (2.10)

    private func askStyle() async {
        await say("And how should it sound and read?")
        prompt = .style
    }

    func chooseStyle(_ style: NarrationStyle) async {
        LucakuHaptics.selection()
        guard prompt == .style else { return }
        prompt = .none
        userSays(raw: Self.styleName(style))
        vm.narrationStyle = style
        await say("Last one. Which voice do you prefer?")
        prompt = .voice
    }

    func chooseVoice(_ voice: Voice) async {
        LucakuHaptics.selection()
        guard prompt == .voice else { return }
        prompt = .none
        userSays(raw: voice.name)
        selectedVoice = voice
        returnToSummary = false
        await showSummary()
    }

    // MARK: Summary (2.11) and start (2.12)

    private func showSummary() async {
        await say("Here's your Lucaku. Ready to start, or want to change anything?")
        prompt = .summary
    }

    func changeTopics() async {
        guard prompt == .summary else { return }
        prompt = .none
        returnToSummary = true
        editingAllTopics = true
        userSays("Change topics")
        await say("Sure. Remove anything you don't want, or tell me what to add.")
        prompt = .understood
    }

    func changeDeliveryOrStyle() async {
        guard prompt == .summary else { return }
        prompt = .none
        returnToSummary = true
        userSays("Change delivery or style")
        await say("No problem. When do you want it ready each day?")
        prompt = .time
    }

    func startLucaku() async {
        guard prompt == .summary else { return }
        prompt = .none
        userSays("Start my Lucaku")
        prompt = .starting
    }

    /// Saves delivery + sound, confirms, completes the notifications step
    /// (left off for now: the push-permission ask belongs after Home) and the
    /// tour step, then hands over to Home. Safe to call again after a
    /// failure: each stage only runs if the backend step hasn't moved past it.
    func runStart() async {
        guard !isRunningStart, let token = tokenProvider() else { return }
        isRunningStart = true
        defer { isRunningStart = false }

        if vm.step == .delivery { await vm.continueFromDelivery(token: token) }
        if vm.step == .sound { await vm.continueFromSound(token: token) }
        if vm.step == .confirm {
            if vm.confirmationMessage == nil { await vm.confirm(token: token) }
            if vm.confirmationMessage != nil { await vm.continueFromConfirm(token: token) }
        }
        if vm.step == .notifications { await vm.setNotifications(enabled: false, token: token) }
        if await flushError() { return }

        if vm.step == .tour || vm.step == .done {
            if !announcedDone {
                announcedDone = true
                await say("Done. I'm researching your first episode now, and your news is already waiting on Home.")
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            forgetSavedChat()   // the conversation is over; nothing to come back to
        await vm.finish(token: token)
            _ = await flushError()
        }
    }

    private func joined(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + " and " + (items.last ?? "")
        }
    }
}

// MARK: - Categories and suggestions

/// Where the listener is. Onboarding's category suggestions used to assume
/// Colombia — the "local" category was literally named "Colombia & your city",
/// which is a label nobody outside Colombia can use, and the lists underneath
/// carried Ecopetrol, CDTs, Millonarios and Karol G.
///
/// The fix is not to make everything generic. The backend's own clarity screen
/// *rejects* vague requests ("How did my favourite team do?" comes back asking
/// which team), so a generic onboarding produces requests that fail later.
/// Instead the country became a variable:
///
/// - Category names are place-neutral ("Local news", "World").
/// - Only the four categories that genuinely depend on where you are take
///   their suggestions from this table: local, politics, markets and sports.
///   Technology, science, health, climate, culture and lifestyle are the same
///   everywhere and were never the problem.
/// - The place is read from the device region, not asked. Onboarding already
///   has enough steps, the region is right for almost everyone, and Interests
///   can change any of it afterwards in a sentence.
/// - Somewhere with no entry here still works: `generic` templates the same
///   shapes off the country's own name, so the app is not broken in a market
///   we have not thought about yet.
struct OnboardingPlace {
    let regionCode: String
    let country: String
    /// Major cities, most prominent first.
    let cities: [String]
    /// How politics is actually named there.
    let politics: [String]
    /// The instruments and institutions people follow there.
    let markets: [String]
    /// Clubs, leagues and teams with a local following.
    let sports: [String]

    static let colombia = OnboardingPlace(
        regionCode: "CO", country: "Colombia",
        cities: ["Bogotá", "Medellín", "Cali", "Barranquilla", "Cartagena", "Santander",
                 "Bucaramanga", "Pereira", "Cúcuta", "Manizales", "Santa Marta", "Villavicencio"],
        politics: ["Congress", "Elections", "Presidency", "Peace process", "Supreme Court", "Corruption cases",
                   "Senate", "Regional elections", "Tax reform", "Health reform", "Public security", "Foreign policy"],
        markets: ["Peso vs dollar", "Ecopetrol", "Banco de la República rates", "Coffee prices", "Inflation", "CDTs",
                  "Stock exchange", "Bancolombia", "Oil and gas", "Jobs and unemployment", "Housing prices", "Avianca"],
        sports: ["Millonarios FC", "Atlético Nacional", "National team", "Copa Libertadores", "Egan Bernal", "World Cup",
                 "Junior de Barranquilla", "América de Cali", "Deportivo Cali", "Liga BetPlay", "Colombian cycling", "Tour de France"]
    )

    static let mexico = OnboardingPlace(
        regionCode: "MX", country: "Mexico",
        cities: ["Mexico City", "Guadalajara", "Monterrey", "Puebla", "Tijuana", "Mérida",
                 "Querétaro", "León", "Cancún", "Toluca", "San Luis Potosí", "Chihuahua"],
        politics: ["Congress", "Elections", "Presidency", "Supreme Court", "Security policy", "State governors",
                   "Senate", "Local elections", "Judicial reform", "Energy policy", "Public spending", "Foreign policy"],
        markets: ["Peso vs dollar", "Banxico rates", "Pemex", "BMV", "Inflation", "Remittances",
                  "Nearshoring", "América Móvil", "Jobs and wages", "Housing prices", "Oil prices", "Trade with the US"],
        sports: ["Club América", "Chivas", "National team", "Liga MX", "Canelo Álvarez", "World Cup",
                 "Cruz Azul", "Pumas", "Tigres", "Rayados de Monterrey", "Liga MX playoffs", "Formula 1"]
    )

    static let spain = OnboardingPlace(
        regionCode: "ES", country: "Spain",
        cities: ["Madrid", "Barcelona", "Valencia", "Seville", "Bilbao", "Málaga",
                 "Zaragoza", "Murcia", "Palma", "Las Palmas", "Alicante", "Valladolid"],
        politics: ["Congreso", "Elections", "Government", "Catalonia", "Regional elections", "Courts",
                   "Senado", "Local elections", "Basque Country", "Immigration policy", "Public spending", "Foreign policy"],
        markets: ["Euro", "ECB rates", "IBEX 35", "Inflation", "Santander", "Housing prices",
                  "Jobs and unemployment", "Tourism", "Telefónica", "Iberdrola", "Energy prices", "Pensions"],
        sports: ["Real Madrid", "FC Barcelona", "LaLiga", "National team", "Champions League", "Carlos Alcaraz",
                 "Atlético de Madrid", "Sevilla FC", "Athletic Club", "La Vuelta", "MotoGP", "Formula 1"]
    )

    static let unitedStates = OnboardingPlace(
        regionCode: "US", country: "United States",
        cities: ["New York", "Los Angeles", "Chicago", "Houston", "Miami", "San Francisco",
                 "Washington DC", "Boston", "Seattle", "Atlanta", "Dallas", "Philadelphia"],
        politics: ["Congress", "Elections", "White House", "Supreme Court", "State politics", "Immigration policy",
                   "Senate", "House", "State governors", "Local elections", "Federal courts", "Foreign policy"],
        markets: ["Fed", "S&P 500", "Inflation", "Interest rates", "Nvidia", "Oil prices",
                  "Jobs report", "Housing market", "Tesla", "Apple", "Crypto", "Dollar"],
        sports: ["NFL", "NBA", "MLB", "College football", "Formula 1", "World Cup",
                 "NHL", "March Madness", "Olympics", "Tennis majors", "Golf majors", "MLS"]
    )

    static let argentina = OnboardingPlace(
        regionCode: "AR", country: "Argentina",
        cities: ["Buenos Aires", "Córdoba", "Rosario", "Mendoza", "La Plata", "Mar del Plata",
                 "Salta", "Tucumán", "Santa Fe", "Neuquén", "Bariloche", "Corrientes"],
        politics: ["Congress", "Elections", "Presidency", "Provinces", "Economic reform", "Courts",
                   "Senate", "Provincial elections", "Labour reform", "Public spending", "Security policy", "Foreign policy"],
        markets: ["Peso vs dollar", "Inflation", "BCRA rates", "Merval", "YPF", "Country risk",
                  "Vaca Muerta", "Agricultural exports", "Jobs and wages", "Housing prices", "Bonds", "Energy prices"],
        sports: ["Boca Juniors", "River Plate", "National team", "Lionel Messi", "Copa Libertadores", "World Cup",
                 "Independiente", "Racing Club", "San Lorenzo", "Liga Profesional", "Los Pumas", "Formula 1"]
    )

    static let known: [OnboardingPlace] = [colombia, mexico, spain, unitedStates, argentina]

    /// Anywhere we have no table for. Templated off the country's own name so
    /// the suggestions are still specific enough for the clarity screen.
    static func generic(country: String) -> OnboardingPlace {
        OnboardingPlace(
            regionCode: "",
            country: country,
            cities: ["\(country) news", "Your city", "Local politics", "Transport", "Public safety", "Housing",
                     "Schools", "Hospitals", "Local business", "Roadworks", "Weather", "Crime"],
            politics: ["\(country) elections", "\(country) parliament", "Government", "Courts",
                       "Public spending", "Foreign policy",
                       "Local elections", "Opposition", "Tax policy", "Health policy",
                       "Immigration policy", "Corruption cases"],
            markets: ["\(country) inflation", "\(country) interest rates", "Stock market",
                      "Currency", "Jobs", "Housing prices",
                      "Energy prices", "Food prices", "Exports", "Banks", "Startups", "Wages"],
            sports: ["\(country) national team", "National league", "World Cup", "Champions League",
                     "Formula 1", "Olympics",
                     "Tennis", "Athletics", "Basketball", "Cycling", "Rugby", "Golf"]
        )
    }

    /// Where this person actually is, as best the phone can tell.
    ///
    /// This used to read `Locale.current.region` alone, and it was wrong for
    /// the founder on his own phone: it offered New York, Los Angeles and
    /// Chicago to someone sitting in Bogotá. The Region setting is a *store
    /// and formatting* preference, not a location — people set it to the
    /// United States once, for an App Store or a payment method, and never
    /// look at it again. Trusting it means confidently showing a Colombian
    /// customer the wrong country on the very first screen that asks them
    /// what they care about.
    ///
    /// The time zone is the better signal. It is set from the actual network
    /// and position, almost nobody overrides it, and it moves when you do.
    /// Region stays as the fallback, and Colombia as the last resort — the
    /// first market, and a better guess than a generic table for an app that
    /// ships in Spanish.
    /// The country's name in the customer's own language -- "Estados Unidos",
    /// not "United States", for a Spanish interface. `country` stays English
    /// because it is also seed data.
    var localizedCountry: String {
        Locale.current.localizedString(forRegionCode: regionCode) ?? country
    }

    /// What to call the "local" category on screen.
    var localCategoryLabel: String { String(localized: "\(localizedCountry) news") }

    static var current: OnboardingPlace {
        if let code = inferredRegionCode {
            if let match = known.first(where: { $0.regionCode == code }) { return match }
            let name = Locale.current.localizedString(forRegionCode: code) ?? code
            return generic(country: name)
        }
        return colombia
    }

    /// Time zone first, Region second.
    static var inferredRegionCode: String? {
        if let fromZone = regionCode(forTimeZone: TimeZone.current.identifier) { return fromZone }
        return Locale.current.region?.identifier
    }

    /// Maps an IANA time-zone identifier onto one of the markets we have a
    /// real list for. Deliberately only covers those: anywhere else falls
    /// through to the Region setting, which is still better than nothing for
    /// a country we have no table for anyway.
    static func regionCode(forTimeZone identifier: String) -> String? {
        let zones: [String: String] = [
            "America/Bogota": "CO",
            "America/Mexico_City": "MX", "America/Monterrey": "MX",
            "America/Cancun": "MX", "America/Tijuana": "MX",
            "Europe/Madrid": "ES", "Atlantic/Canary": "ES",
            "America/Argentina/Buenos_Aires": "AR", "America/Buenos_Aires": "AR",
        ]
        if let exact = zones[identifier] { return exact }
        if identifier.hasPrefix("America/Argentina/") { return "AR" }
        return nil
    }
}

enum OnboardingCategories {
    static let pageSize = 6

    struct Spec: Identifiable, Equatable {
        let id: String

        /// The wire value. Stays English: it travels to the backend as
        /// `category` and is matched against English names there.
        let label: String

        /// What the customer reads. Looked up by the English label, so a
        /// category with no translation shows its English name rather than
        /// a blank or a raw key.
        ///
        /// "Local news" is the exception, and it is named for the country
        /// instead. "Local" never said local to *what*: someone in Bogotá
        /// could reasonably read it as their city, their department or the
        /// country, and the three are different products. "Colombia news"
        /// is unambiguous, and the app already knows the country well
        /// enough to put a local football club in the input hint.
        var displayLabel: String {
            guard id == "local" else { return String(localized: String.LocalizationValue(label)) }
            return OnboardingPlace.current.localCategoryLabel
        }

        let symbol: String
        let example: String
        let topics: [String]

        /// A page of up to `pageSize` chips starting at `offset`.
        ///
        /// This used to wrap with `% topics.count`, which was silently fatal:
        /// every list here held exactly `pageSize` items, so `offset + i`
        /// modulo the count came back to `i` and page 2 was page 1, verbatim.
        /// "More ideas" therefore could not show a new idea in any category,
        /// in any country — it only appended "Here are a few more." to the
        /// transcript under an unchanged set of chips. Clamping instead means
        /// running out of ideas is visible to the caller (see `hasMore`)
        /// rather than disguised as an endless supply of the same six.
        func page(offset: Int) -> [String] {
            guard !topics.isEmpty, offset < topics.count else { return [] }
            let start = max(0, offset)
            return Array(topics[start..<min(start + pageSize, topics.count)])
        }

        /// Whether a page after `offset` would hold anything not already shown.
        /// The "More ideas" button is hidden when this is false, so the app
        /// never offers something it cannot deliver.
        func hasMore(after offset: Int) -> Bool {
            offset + pageSize < topics.count
        }
    }

    /// The 12 categories, in spec order. Ids match the backend's interest ids
    /// where one exists (`lifestyle` has none). Four of them take their
    /// suggestions from `OnboardingPlace`; the rest are the same everywhere.
    static var all: [Spec] { specs(for: OnboardingPlace.current) }

    static func specs(for place: OnboardingPlace) -> [Spec] {
        [
            Spec(id: "local", label: "Local news", symbol: "mappin.and.ellipse",
                 example: "\(place.cities.first ?? "your city"), or your region",
                 topics: place.cities),
            Spec(id: "politics", label: "Politics & government", symbol: "building.columns",
                 example: "Congress, or the elections",
                 topics: place.politics),
            Spec(id: "world", label: "World", symbol: "globe",
                 example: "United States, or Ukraine",
                 // The country you are in is not "world news" to you, so it is
                 // deliberately absent from this list.
                 topics: worldTopics(excluding: place)),
            Spec(id: "markets", label: "Economy & business", symbol: "chart.line.uptrend.xyaxis",
                 example: "inflation, or the stock market",
                 topics: place.markets),
            Spec(id: "personal_finance", label: "Personal finance", symbol: "banknote",
                 example: "savings, or taxes",
                 topics: ["Savings", "Taxes", "Mortgages", "Pensions", "Credit cards", "Investing",
                          "Budgeting", "Interest rates", "Insurance", "Student loans", "Retirement planning", "Side income"]),
            Spec(id: "technology", label: "Technology & AI", symbol: "cpu",
                 example: "AI, or Apple",
                 topics: ["AI", "Apple", "OpenAI", "Cybersecurity", "AI startups", "Nvidia",
                          "Google", "Big Tech regulation", "Chips", "Privacy and data", "Smartphones", "Quantum computing"]),
            Spec(id: "science", label: "Science & space", symbol: "atom",
                 example: "space, or NASA missions",
                 topics: ["Space", "NASA missions", "Physics", "Astronomy", "Robotics", "Biology",
                          "Genetics", "Neuroscience", "Archaeology", "Chemistry", "Mars missions", "Telescopes"]),
            Spec(id: "health", label: "Health & wellness", symbol: "heart",
                 example: "running, or sleep",
                 topics: ["Running", "Sleep", "Nutrition", "Mental health", "Cancer research", "Fitness",
                          "Longevity", "Vaccines", "Heart health", "Diabetes", "Public health", "Strength training"]),
            Spec(id: "climate", label: "Climate & environment", symbol: "leaf",
                 example: "renewable energy, or extreme weather",
                 topics: ["Climate change", "Renewable energy", "Extreme weather", "Deforestation", "Oceans", "Recycling",
                          "Emissions", "Electric vehicles", "Solar power", "Wind power", "Wildlife", "Water scarcity"]),
            Spec(id: "sports", label: "Sports", symbol: "sportscourt",
                 example: "your club, or the national team",
                 topics: place.sports),
            Spec(id: "entertainment", label: "Culture & entertainment", symbol: "music.note",
                 example: "series, or music releases",
                 topics: ["Series", "Movies", "Music releases", "Oscars", "Netflix", "Books",
                          "Streaming", "Concerts", "Video games", "Theatre", "Art and museums", "Festivals"]),
            Spec(id: "lifestyle", label: "Lifestyle & travel", symbol: "airplane",
                 example: "travel deals, or cars",
                 topics: ["Travel deals", "Cars", "Food", "Fashion", "Home design", "Cities to visit",
                          "Flights and airlines", "Hotels", "Restaurants", "Gardening", "Pets", "Coffee"]),
        ]
    }

    /// Countries and regions, with the listener's own left out — it belongs in
    /// Local news, not World.
    private static func worldTopics(excluding place: OnboardingPlace) -> [String] {
        let pool = ["United States", "Europe", "China", "Latin America", "Ukraine",
                    "Middle East", "Venezuela", "Mexico", "Brazil", "India",
                    "Russia", "Africa", "United Kingdom", "Japan", "Canada", "European Union"]
        return Array(pool.filter { !$0.localizedCaseInsensitiveContains(place.country) }.prefix(12))
    }

    private static let keywords: [(category: String, words: [String])] = [
        ("Sports", ["arsenal", "football", "soccer", "world cup", "champions", "nba", "tennis", "formula", "f1",
                    "millonarios", "nfl", "olympics", "premier", "messi", "djokovic", "golf", "cycling", "league"]),
        ("Technology & AI", ["ai", "openai", "apple", "google", "startups", "startup", "tech", "cybersecurity",
                             "nvidia", "software", "chips"]),
        ("Personal finance", ["savings", "mortgage", "budget", "pension", "taxes", "tax", "retirement"]),
        ("Economy & business", ["stock", "stocks", "amazon", "bitcoin", "crypto", "interest", "oil", "markets",
                                "market", "inflation", "economy", "business", "dollar", "tesla", "peso", "euro"]),
        ("Politics & government", ["election", "elections", "president", "congress", "senate", "politics", "government"]),
        ("Climate & environment", ["climate", "weather", "emissions", "environment"]),
        ("Health & wellness", ["health", "vaccine", "vaccines", "medicine", "wellness", "cancer"]),
        ("Science & space", ["nasa", "space", "science", "physics"]),
        ("Culture & entertainment", ["movie", "movies", "film", "music", "oscars", "netflix", "celebrity", "culture"]),
        ("Lifestyle & travel", ["travel", "food", "recipes", "fashion", "lifestyle"]),
        ("World", ["war", "ukraine", "gaza", "europe", "china", "world"]),
    ]

    /// Local news is matched off the listener's own place rather than a fixed
    /// keyword list, so "Medellín" lands in Local news for a Colombian and
    /// "Guadalajara" does for someone in Mexico.
    /// Which category a topic belongs under, or nil when we genuinely cannot
    /// tell.
    ///
    /// Two things were wrong. The match was accent-sensitive, so somebody in
    /// Bogotá typing "bogota" did not match the city list's "Bogotá" and
    /// their own capital was not filed under Local news. And when nothing
    /// matched it returned the string "Your topics", which was then printed
    /// under the topic as if it were a category — a label that tells the
    /// reader nothing and is not true of anything.
    ///
    /// `geography` is the place the model itself pulled out of the request,
    /// which beats any keyword list: a request about a city the app has
    /// never heard of still lands as local or world news.
    static func guess(for text: String, geography: String? = nil) -> String? {
        let place = OnboardingPlace.current
        let fold: (String) -> String = {
            $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        }
        let homeNames = ([place.country] + place.cities).map(fold)

        let lower = fold(text)
        let words = Set(lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
        let foldedGeo = geography.map(fold)

        // Home first: a request about somewhere the customer lives is local
        // news whatever else it is about.
        if let foldedGeo, homeNames.contains(where: { foldedGeo.contains($0) || $0.contains(foldedGeo) }) {
            return "Local news"
        }
        if homeNames.contains(where: { lower.contains($0) }) { return "Local news" }

        // Subject before place. Geography used to win outright, which filed
        // Arsenal under World because the model had correctly said England.
        for entry in keywords {
            for word in entry.words {
                let w = fold(word)
                if w.contains(" ") ? lower.contains(w) : words.contains(w) { return entry.category }
            }
        }

        // Somewhere else in the world, and nothing more specific known.
        if foldedGeo?.isEmpty == false { return "World" }
        return nil
    }

    static func suggestions(for category: String) -> [String] {
        all.first(where: { $0.label == category })?.topics ?? []
    }

    static func symbol(for label: String) -> String {
        all.first(where: { $0.label == label })?.symbol ?? "newspaper"
    }
}

// MARK: - Layout helper

/// Wrapping row layout for chips.
private struct WrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var width: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Header, bubbles

private struct Avatar: View {
    var size: CGFloat = 26

    var body: some View {
        // Both glyphs in onPrimaryFill, and the dot is NOT drawn in `accent`.
        //
        // It used to be: `primaryFill` IS `accent` (see LucakuColor), so the
        // dot was accent on accent -- invisible. What survived was a bare
        // lowercase "l", which at 36pt reads as a capital I, and the mark
        // stopped looking like the "lucaku." wordmark it is derived from.
        // The brand colour is carried by the circle; the glyphs sit on it.
        HStack(spacing: 0) {
            Text("l")
            Text(".")
        }
        .foregroundStyle(LucakuColor.onPrimaryFill)
        .font(.system(size: size * 0.55, weight: .heavy))
        .tracking(-0.3)   // matches Wordmark, so the two read as one mark
        .frame(width: size, height: size)
        .background(Circle().fill(LucakuColor.primaryFill))
        .accessibilityHidden(true)
    }
}

private struct ChatHeader: View {
    let status: String

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: LucakuSpacing.sp3) {
                Avatar(size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lucaku")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(LucakuColor.textPrimary)
                        .lineLimit(1)
                    Text(status)
                        .font(LucakuTypography.caption1)
                        .foregroundStyle(LucakuColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            // The four-step progress bar that used to sit here — Topics,
            // Details, Delivery, Style — was the most out-of-place thing on
            // the screen. It is a web form wizard, and it told the person
            // they were filling out a form while everything below it tried
            // to be a conversation. No messaging app has one. `step` is kept
            // on the type because the flow still reports progress; nothing
            // draws it.
        }
        .padding(.horizontal, LucakuSpacing.sp4)
        .padding(.top, LucakuSpacing.sp2)
        .padding(.bottom, LucakuSpacing.sp2)
        .background(LucakuColor.bg)
        .overlay(alignment: .bottom) {
            Rectangle().fill(LucakuColor.borderSoft).frame(height: 0.5)
        }
    }
}

private struct MessageRow: View {
    let message: OnboardingChatFlow.Message
    let showAvatar: Bool

    var body: some View {
        switch message.role {
        case .lucaku:
            HStack(alignment: .bottom, spacing: LucakuSpacing.sp2) {
                if showAvatar {
                    Avatar()
                } else {
                    Color.clear.frame(width: 26, height: 1)
                }
                Text(message.text)
                    .font(.system(size: 16))
                    .foregroundStyle(LucakuColor.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    // Filled, no outline. A hairline border around a white
                    // bubble on a near-white ground is what made these read as
                    // web elements rather than messages: no messaging app on
                    // the phone draws one.
                    .background(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 18, bottomLeadingRadius: 6,
                            bottomTrailingRadius: 18, topTrailingRadius: 18, style: .continuous
                        ).fill(LucakuColor.fill)
                    )
                Spacer(minLength: 40)
            }
        case .user:
            HStack {
                Spacer(minLength: 60)
                Text(message.text)
                    .font(.system(size: 16))
                    .foregroundStyle(LucakuColor.onPrimaryFill)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 18, bottomLeadingRadius: 18,
                            bottomTrailingRadius: 6, topTrailingRadius: 18, style: .continuous
                        ).fill(LucakuColor.primaryFill)
                    )
            }
        }
    }
}

private struct TypingRow: View {
    @State private var phase = 0
    private let timer = Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(alignment: .bottom, spacing: LucakuSpacing.sp2) {
            Avatar()
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(LucakuColor.textSecondary)
                        .frame(width: 7, height: 7)
                        .opacity(phase == index ? 1 : 0.35)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            // Same fill as a message bubble: this is a bubble being written,
            // and a white capsule with a border beside filled grey ones reads
            // as a different kind of object.
            .background(Capsule().fill(LucakuColor.fill))
            Spacer(minLength: 0)
        }
        .onReceive(timer) { _ in phase = (phase + 1) % 3 }
        .accessibilityLabel("Lucaku is typing")
    }
}

/// Live dictation line (2.2): the word being heard right now is the accent.
private struct ListeningStrip: View {
    let transcript: String

    var body: some View {
        spoken
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private var spoken: Text {
        let words = transcript.split(separator: " ").map(String.init)
        guard let last = words.last else { return Text("") }
        let head = words.dropLast().joined(separator: " ")
        let lead = head.isEmpty ? Text("") : Text(head + " ").foregroundColor(LucakuColor.textPrimary)
        return lead + Text(last).foregroundColor(LucakuColor.accent)
    }
}

// MARK: - Buttons and card chrome

private let cardIndent: CGFloat = 34

private struct PrimaryButton: View {
    let title: String
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(LucakuColor.onPrimaryFill)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LucakuColor.primaryFill)
                )
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

/// Filled-gray secondary action.
private struct SecondaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(LucakuColor.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LucakuColor.fill))
        }
        .buttonStyle(.plain)
    }
}

/// Transparent tertiary action.
private struct TextButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(LucakuColor.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 46)
        }
        .buttonStyle(.plain)
    }
}

/// Stack for the buttons of a simple prompt, aligned under Lucaku's bubble.
private struct ChoiceButtons<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: LucakuSpacing.sp2) { content }
            .padding(.leading, cardIndent)
    }
}

private struct CardBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: LucakuSpacing.sp3) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LucakuColor.surface))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(LucakuColor.border, lineWidth: 1)
            )
            .padding(.leading, cardIndent)
    }
}

/// Card title (15/700) with an optional 13pt secondary subtitle.
private struct CardTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(LucakuColor.textPrimary)
                .lineLimit(2)
            if let subtitle {
                Text(subtitle)
                    .font(LucakuTypography.footnote)
                    .foregroundStyle(LucakuColor.textSecondary)
                    .lineLimit(2)
            }
        }
    }
}

private struct IconTile: View {
    let symbol: String
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(LucakuColor.icon)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LucakuColor.iconTile))
    }
}

private struct Chip: View {
    let title: String
    var isSelected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isSelected {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                }
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(isSelected ? LucakuColor.onPrimaryFill : LucakuColor.textPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(Capsule().fill(isSelected ? LucakuColor.primaryFill : LucakuColor.fill))
        }
        .buttonStyle(.plain)
    }
}

/// Outlined quick reply with an icon.
private struct QuickReply: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(LucakuColor.textPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .overlay(Capsule().strokeBorder(LucakuColor.textPrimary, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }
}

/// Option row: title (one line), blurb (max two lines), radio mark.
private struct OptionRow: View {
    let title: String
    var subtitle: String?
    /// A line of the thing itself, shown as the customer would hear it.
    var sample: String?
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: LucakuSpacing.sp3) {
                if let symbol { IconTile(symbol: symbol) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(LucakuColor.textPrimary)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(LucakuTypography.footnote)
                            .foregroundStyle(LucakuColor.textSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    if let sample {
                        Text(sample)
                            .font(.system(size: 13, design: .serif))
                            .italic()
                            .foregroundStyle(LucakuColor.textSecondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 5)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(LucakuColor.textTertiary)
            }
            .padding(LucakuSpacing.sp3)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LucakuColor.fill))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Prompt cards

/// 2.1: Guide me (and "I'm done with topics" once any topic exists).
private struct StartChoices: View {
    @ObservedObject var flow: OnboardingChatFlow

    var body: some View {
        WrapLayout {
            QuickReply(title: String(localized: "Guide me"), symbol: "safari") { Task { await flow.guideMe() } }
            if flow.hasTopics {
                QuickReply(title: String(localized: "I'm done with topics"), symbol: "checkmark") { Task { await flow.done(userText: "I'm done with topics") } }
            }
        }
        .padding(.leading, cardIndent)
    }
}

/// 2.3: what I understood. Each topic with its category and a remove button.
private struct UnderstoodCard: View {
    @ObservedObject var flow: OnboardingChatFlow

    var body: some View {
        VStack(spacing: LucakuSpacing.sp2) {
            CardBox {
                CardTitle(
                    title: flow.editingAllTopics ? "Your topics" : "Here's what I understood",
                    subtitle: "Tap ✕ to remove anything that's wrong."
                )
                if flow.topicsToConfirm.isEmpty {
                    Text("Nothing here yet. Type or say what to follow.")
                        .font(LucakuTypography.subhead)
                        .foregroundStyle(LucakuColor.textSecondary)
                        .lineLimit(2)
                }
                ForEach(flow.topicsToConfirm) { topic in
                    HStack(spacing: LucakuSpacing.sp3) {
                        IconTile(symbol: OnboardingCategories.symbol(for: topic.category ?? ""), size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(topic.label)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(LucakuColor.textPrimary)
                                .lineLimit(2)
                            // No line at all when the category is unknown.
                            // A subtitle reading "Your topics" under a topic
                            // says nothing and looks like a mistake.
                            if let category = topic.category {
                                Text(category)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(LucakuColor.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        Button {
                            Task { await flow.removeTopic(topic) }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(LucakuColor.textSecondary)
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(LucakuColor.fill))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(topic.label)")
                    }
                    .frame(minHeight: 44)
                }
            }
            ChoiceButtons {
                PrimaryButton(
                    title: flow.editingAllTopics ? "Done" : "Yes, that's right",
                    isEnabled: !flow.topicsToConfirm.isEmpty || flow.editingAllTopics
                ) { Task { await flow.confirmUnderstood() } }
                if !flow.editingAllTopics {
                    SecondaryButton(title: "Add or change something") { Task { await flow.addOrChange() } }
                }
            }
        }
    }
}

/// 2.4 / 2.5: multi-select suggestions.
private struct SuggestionsCard: View {
    @ObservedObject var flow: OnboardingChatFlow

    var body: some View {
        let count = flow.selectedSuggestions.count
        VStack(spacing: LucakuSpacing.sp2) {
            CardBox {
                CardTitle(title: "You might also like", subtitle: flow.suggestionSubtitle)
                WrapLayout {
                    ForEach(flow.suggestionChoices, id: \.self) { item in
                        Chip(title: item, isSelected: flow.selectedSuggestions.contains(item)) {
                            flow.toggleSuggestion(item)
                        }
                    }
                }
            }
            ChoiceButtons {
                PrimaryButton(title: count > 0 ? "Add \(count) selected" : "Add selected", isEnabled: count > 0) {
                    Task { await flow.addSelectedSuggestions() }
                }
                SecondaryButton(title: "Suggest more") { Task { await flow.suggestMore() } }
                TextButton(title: "I'm done adding topics") { Task { await flow.done(userText: "I'm done adding topics") } }
            }
        }
    }
}

/// 2.6: the 12 categories as tiles inside the chat.
private struct CategoriesCard: View {
    @ObservedObject var flow: OnboardingChatFlow
    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        let count = flow.selectedCategoryIds.count
        VStack(spacing: LucakuSpacing.sp2) {
            CardBox {
                CardTitle(title: String(localized: "Main news categories"), subtitle: String(localized: "Pick as many as you like."))
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(OnboardingCategories.all) { category in
                        tile(category)
                    }
                }
            }
            ChoiceButtons {
                PrimaryButton(
                    title: count > 0 ? String(localized: "Continue with \(count)") : String(localized: "Pick at least one"),
                    isEnabled: count > 0
                ) { Task { await flow.confirmCategories() } }
            }
        }
    }

    private func tile(_ category: OnboardingCategories.Spec) -> some View {
        let selected = flow.selectedCategoryIds.contains(category.id)
        return Button {
            flow.toggleCategory(category.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "checkmark" : category.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selected ? LucakuColor.onPrimaryFill : LucakuColor.icon)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(selected ? LucakuColor.primaryFill : LucakuColor.iconTile)
                    )
                Text(category.displayLabel)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LucakuColor.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LucakuColor.fill))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? LucakuColor.textPrimary : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }
}

/// 2.7 / 2.8: one category at a time, multi-select chips.
private struct DetailCard: View {
    @ObservedObject var flow: OnboardingChatFlow

    var body: some View {
        VStack(spacing: LucakuSpacing.sp2) {
            if !flow.detailChipsCollapsed {
                CardBox {
                    CardTitle(
                        title: flow.currentCategory?.displayLabel ?? String(localized: "Details"),
                        subtitle: "\(flow.categoryNumber) of \(flow.categoryTotal). Tap to add, or type your own below."
                    )
                    WrapLayout {
                        ForEach(flow.detailChoices, id: \.self) { item in
                            Chip(title: item, isSelected: flow.selectedDetails.contains(item)) {
                                flow.toggleDetail(item)
                            }
                        }
                    }
                }
            }
            ChoiceButtons {
                // Collapsed once the customer starts typing — see
                // `detailChipsCollapsed`. One tap brings them back.
                if flow.detailChipsCollapsed {
                    SecondaryButton(title: "Show ideas") { flow.showDetailIdeas() }
                }
                PrimaryButton(title: flow.nextCategoryTitle) { Task { await flow.nextCategoryTapped() } }
                // Offered only while there are ideas left to show. A button
                // that answers "Here are a few more." with the same six chips
                // is worse than no button — see Spec.page(offset:).
                if flow.hasMoreDetailIdeas {
                    SecondaryButton(title: "More ideas") { Task { await flow.moreDetailIdeas() } }
                }
                TextButton(title: "I'm done, skip the rest") { Task { await flow.skipRestOfDetails() } }
            }
        }
    }
}

/// 2.9: delivery time.
private struct TimeCard: View {
    @ObservedObject var flow: OnboardingChatFlow

    private let options: [(String, Int, Int)] = [
        ("6:00 AM", 6, 0), ("6:30 AM", 6, 30), ("7:00 AM", 7, 0),
        ("8:00 AM", 8, 0), ("12:30 PM", 12, 30), ("6:00 PM", 18, 0),
    ]

    var body: some View {
        CardBox {
            WrapLayout {
                ForEach(options, id: \.0) { option in
                    Chip(title: option.0) { Task { await flow.chooseTime(option.0, hour: option.1, minute: option.2) } }
                }
            }
        }
    }
}

/// 2.9: maximum length.
private struct LengthCard: View {
    @ObservedObject var flow: OnboardingChatFlow

    private let options: [(String, Int?)] = [
        ("Up to 5 min", 5), ("Up to 10 min", 10), ("Up to 15 min", 15), ("As long as it needs", nil),
    ]

    var body: some View {
        CardBox {
            WrapLayout {
                ForEach(options, id: \.0) { option in
                    Chip(title: option.0) { Task { await flow.chooseLength(option.1, label: option.0) } }
                }
            }
        }
    }
}

/// 2.10: style.
private struct StyleCard: View {
    @ObservedObject var flow: OnboardingChatFlow

    private func blurb(_ style: NarrationStyle) -> String {
        switch style {
        case .news: return "Neutral and concise, just the facts"
        case .story: return "Narrative, with context and a bit of an arc"
        case .casual: return "Like a friend catching you up"
        case .dialogue: return "Two people talking it through, like a podcast"
        }
    }

    /// One piece of news written three ways.
    ///
    /// "Narrative, with context and a bit of an arc" describes a style
    /// without letting anyone hear it, and this is a choice about what the
    /// customer will be listening to at six in the morning. The same story
    /// in each voice settles it in a second, and the differences only show
    /// when the facts are held constant.
    private func sample(_ style: NarrationStyle) -> String {
        switch style {
        case .news:
            return "“The Bank of the Republic held rates at 9.25% on Friday, its third hold in a row.”"
        case .story:
            return "“For the third meeting running, the Bank of the Republic sat on its hands — rates stay at 9.25%, and the pressure is building.”"
        case .casual:
            return "“No change on rates again — still 9.25%. That's three meetings in a row now.”"
        case .dialogue:
            return "“— Rates held at 9.25%, third meeting running.\n— Third? So they're not moving before the new year.”"
        }
    }

    var body: some View {
        CardBox {
            ForEach(NarrationStyle.allCases) { style in
                OptionRow(
                    title: OnboardingChatFlow.styleName(style),
                    subtitle: blurb(style),
                    sample: sample(style)
                ) {
                    Task { await flow.chooseStyle(style) }
                }
            }
        }
    }
}

/// 2.10: voice.
private struct VoiceCard: View {
    @ObservedObject var flow: OnboardingChatFlow

    var body: some View {
        CardBox {
            ForEach(OnboardingChatFlow.Voice.allCases) { voice in
                OptionRow(title: voice.name, subtitle: voice.blurb, symbol: "waveform") {
                    Task { await flow.chooseVoice(voice) }
                }
            }
        }
    }
}

/// 2.11: your Lucaku.
private struct SummaryCard: View {
    @ObservedObject var flow: OnboardingChatFlow

    var body: some View {
        VStack(spacing: LucakuSpacing.sp2) {
            CardBox {
                CardTitle(title: "Your Lucaku")
                row(symbol: "star", title: "You follow", value: flow.summaryTopics, first: true)
                row(symbol: "clock", title: "Ready every day at", value: flow.deliveryTimeText)
                row(symbol: "timer", title: "Length", value: flow.lengthText)
                row(symbol: "text.alignleft", title: "Style", value: flow.styleName)
                row(symbol: "waveform", title: "Voice", value: flow.selectedVoice.name)
            }
            ChoiceButtons {
                PrimaryButton(title: "Start my Lucaku") { Task { await flow.startLucaku() } }
                SecondaryButton(title: "Change topics") { Task { await flow.changeTopics() } }
                SecondaryButton(title: "Change delivery or style") { Task { await flow.changeDeliveryOrStyle() } }
            }
        }
    }

    private func row(symbol: String, title: String, value: String, first: Bool = false) -> some View {
        HStack(alignment: .top, spacing: LucakuSpacing.sp3) {
            IconTile(symbol: symbol, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(LucakuColor.textSecondary)
                    .lineLimit(1)
                Text(value)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LucakuColor.textPrimary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, first ? 0 : LucakuSpacing.sp1)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(LucakuColor.borderSoft).frame(height: 0.5).offset(y: -LucakuSpacing.sp2) }
        }
    }
}

/// 2.12: starting. Runs the save + confirm sequence, then Home.
///
/// The task lives on the whole step, never on one branch of the if/else, and
/// `didAttempt` keeps a failed attempt from leaving a permanent spinner: after
/// a failure the "Try again" button calls `attempt()` directly, because `.task`
/// does not refire just because `isRunningStart` flipped back to false. (The
/// earlier version put the task on a branch that `isConfirming` swapped out,
/// which cancelled the request mid-flight and looped forever.)
private struct StartingCard: View {
    @ObservedObject var flow: OnboardingChatFlow
    @State private var didAttempt = false

    var body: some View {
        VStack(spacing: LucakuSpacing.sp3) {
            if flow.isRunningStart || !didAttempt {
                HStack(spacing: LucakuSpacing.sp3) {
                    ProgressView().tint(LucakuColor.textSecondary)
                    Text("Setting up your first episode…")
                        .font(LucakuTypography.subhead)
                        .foregroundStyle(LucakuColor.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 46)
            } else {
                PrimaryButton(title: "Try again") { Task { await attempt() } }
            }
        }
        .padding(.leading, cardIndent)
        .task {
            guard !didAttempt, !flow.isRunningStart else { return }
            await attempt()
        }
    }

    private func attempt() async {
        await flow.runStart()
        didAttempt = true
    }
}

#Preview {
    OnboardingView(onFinished: {})
        .environmentObject(SessionStore())
}
