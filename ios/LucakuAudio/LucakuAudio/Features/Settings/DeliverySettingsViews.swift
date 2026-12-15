import SwiftUI

// MARK: - 7.1-7.6 Delivery & voice settings
//
// Backed by GET/PATCH /api/profile through `SettingsViewModel` (voice,
// narration style, language, delivery time / timezone, max length).

struct DeliverySettingsPage: View {
    /// The stored value is a catalogue key ("valentina"), not something to
    /// show anyone.
    static func voiceName(_ id: String) -> String {
        InterestsViewModel.Voice.catalogue.first { $0.id == id }?.name
            ?? InterestsViewModel.Voice.catalogue.first?.name ?? "Default"
    }

    @ObservedObject var viewModel: SettingsViewModel
    @EnvironmentObject private var session: SessionStore
    @State private var showTimeWheel = false

    var body: some View {
        ProfilePage(title: "Delivery & voice", backTitle: "Back") {
            if case .loaded = viewModel.loadState {
                settingsBody
                saveBar
                    .padding(.top, 24)
                    .padding(.bottom, 96) // keeps Save clear of the mini player
            } else {
                unavailable
            }
        }
    }

    // MARK: Loaded

    private var settingsBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProfileSectionLabel(text: "Delivery")
            ProfileCard {
                ProfileCardRow(title: "Daily delivery time", symbol: "clock") {
                    ProfileSwitch(isOn: $viewModel.hasDeliveryTime.animation())
                }
                if viewModel.hasDeliveryTime {
                    ProfileCardDivider(inset: 52)
                    ProfileCardRow(title: "Time", alignsToSymbolColumn: true) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { showTimeWheel.toggle() }
                        } label: {
                            Text(ProfileFormat.time12(viewModel.deliveryTime))
                                .font(.system(size: 17))
                                .foregroundStyle(LucakuColor.textPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(LucakuColor.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    if showTimeWheel {
                        DatePicker("Time", selection: $viewModel.deliveryTime, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            .frame(height: 160)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                    }
                }
                ProfileCardDivider(inset: 52)
                NavigationLink(value: ProfileRoute.timezone) {
                    ProfileCardRow(title: "Time zone", symbol: "globe") {
                        valueWithChevron(Self.friendly(viewModel.deliveryTimezone))
                    }
                }
                .buttonStyle(.plain)
                ProfileCardDivider(inset: 52)
                NavigationLink(value: ProfileRoute.maxLength) {
                    ProfileCardRow(title: "Max episode length", symbol: "timer") {
                        valueWithChevron(Self.lengthLabel(viewModel.maxLengthMinutes))
                    }
                }
                .buttonStyle(.plain)
            }
            ProfileNote(text: "Changing your delivery time reschedules your next episode; other changes apply from your next episode.")

            ProfileSectionLabel(text: "Voice")
            ProfileCard {
                ProfileCardRow(title: "Narration style", symbol: "bubble.left") {
                    Menu {
                        Picker("Narration style", selection: $viewModel.narrationStyle) {
                            ForEach(NarrationStyle.allCases) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                    } label: {
                        menuLabel(viewModel.narrationStyle.displayName)
                    }
                }
                ProfileCardDivider(inset: 52)
                // Was a free-text "Voice ID" field with the note "There's no
                // voice catalogue yet. Enter a voice ID directly if you have
                // one." That is a developer control: nobody using the app
                // knows what a voice id is, and the catalogue it says does
                // not exist has existed for a while -- onboarding has been
                // offering Valentina and Andres by name the whole time.
                ProfileCardRow(title: "Voice", symbol: "waveform") {
                    Menu {
                        Picker("Voice", selection: $viewModel.voiceId) {
                            ForEach(InterestsViewModel.Voice.catalogue, id: \.id) { voice in
                                Text(voice.name).tag(voice.id)
                            }
                        }
                    } label: {
                        menuLabel(Self.voiceName(viewModel.voiceId))
                    }
                }
            }
            ProfileNote(text: "The voice that reads your episode.")

            ProfileSectionLabel(text: "Language")
            ProfileCard {
                NavigationLink(value: ProfileRoute.language) {
                    ProfileCardRow(title: "Language", symbol: "globe") {
                        valueWithChevron(viewModel.language.displayName)
                    }
                }
                .buttonStyle(.plain)
            }
            ProfileNote(text: "Your episodes and news, not the app's own menus.")
        }
    }

    private func valueWithChevron(_ value: String) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.system(size: 17))
                .foregroundStyle(LucakuColor.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 170, alignment: .trailing)
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LucakuColor.textTertiary)
        }
    }

    private func menuLabel(_ value: String) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.system(size: 17))
                .foregroundStyle(LucakuColor.textSecondary)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LucakuColor.textSecondary)
        }
    }

    // MARK: Not loaded

    private var unavailable: some View {
        VStack(spacing: 8) {
            Text(unavailableTitle)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(LucakuColor.textPrimary)
            Text(unavailableDetail)
                .font(.system(size: 15))
                .foregroundStyle(LucakuColor.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private var unavailableTitle: String {
        switch viewModel.loadState {
        case .noProfile: return "Finish setup first"
        case .failed: return "Couldn't load your settings"
        default: return "Loading your settings..."
        }
    }

    private var unavailableDetail: String {
        switch viewModel.loadState {
        case .noProfile: return "Your profile hasn't been created yet. Complete onboarding first."
        case .failed(let message): return message
        default: return ""
        }
    }

    // MARK: Save bar (7.6 shows the confirmation messages)

    private var saveBar: some View {
        VStack(spacing: 8) {
            if let saveError = viewModel.saveError {
                Text(saveError)
                    .font(.system(size: 13))
                    .foregroundStyle(LucakuColor.destructive)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !viewModel.saveMessages.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(viewModel.saveMessages.prefix(2), id: \.self) { message in
                        Text(message)
                            .font(.system(size: 13))
                            .foregroundStyle(LucakuColor.textSecondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ProfilePrimaryButton(
                title: "Save changes",
                isLoading: viewModel.isSaving,
                isEnabled: viewModel.hasPendingChanges
            ) {
                guard let token = session.accessToken else { return }
                Task { await viewModel.save(token: token) }
            }
        }
    }

    static func friendly(_ identifier: String) -> String {
        identifier.replacingOccurrences(of: "_", with: " ")
    }

    /// The length *setting*, which is a ceiling -- never a real episode's
    /// duration. ProfileComponents.minutesLabel renders those, from actual
    /// seconds, and stays a flat number.
    static func lengthLabel(_ minutes: Int?) -> String {
        guard let minutes else { return "No limit" }
        return "Up to \(minutes) min"
    }
}

// MARK: - 7.4 Time zone

/// Real IANA identifiers (`TimeZone.knownTimeZoneIdentifiers`), searchable.
/// `delivery_timezone` accepts any valid IANA name server-side.
struct ProfileTimezonePage: View {
    @ObservedObject var viewModel: SettingsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var identifiers: [String] {
        let all = TimeZone.knownTimeZoneIdentifiers.sorted()
        guard !query.isEmpty else { return all }
        return all.filter { DeliverySettingsPage.friendly($0).localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        ProfilePage(title: "Time zone", backTitle: "Back") {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(LucakuColor.textSecondary)
                TextField("Search", text: $query)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.system(size: 16))
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(LucakuColor.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.top, 12)

            LazyVStack(spacing: 0) {
                ForEach(identifiers, id: \.self) { identifier in
                    Button {
                        viewModel.deliveryTimezone = identifier
                        dismiss()
                    } label: {
                        HStack {
                            Text(DeliverySettingsPage.friendly(identifier))
                                .font(.system(size: 16))
                                .foregroundStyle(LucakuColor.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            if identifier == viewModel.deliveryTimezone {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(LucakuColor.textPrimary)
                            }
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    ProfileSeparator()
                }
            }
            .padding(.top, 8)
        }
    }
}

// MARK: - 7.5 Max episode length

struct ProfileMaxLengthPage: View {
    @ObservedObject var viewModel: SettingsViewModel
    @Environment(\.dismiss) private var dismiss

    /// Convenient stops along `max_length_minutes` (plain `int | None` server-side);
    /// "No limit" maps to `nil`, which the view model sends as `clear_max_length`.
    private let presets: [Int?] = [nil, 5, 10, 15, 20, 30, 45, 60]

    var body: some View {
        ProfilePage(
            title: "Max episode length",
            subtitle: "A ceiling, never a target. Lucaku stops sooner when there's less to say.",
            backTitle: "Back"
        ) {
            VStack(spacing: 0) {
                ForEach(presets, id: \.self) { preset in
                    Button {
                        viewModel.maxLengthMinutes = preset
                        dismiss()
                    } label: {
                        HStack {
                            Text(preset.map { "\($0) minutes" } ?? "No limit")
                                .font(.system(size: 16))
                                .foregroundStyle(LucakuColor.textPrimary)
                            Spacer()
                            if preset == viewModel.maxLengthMinutes {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(LucakuColor.textPrimary)
                            }
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    ProfileSeparator()
                }
            }
            .padding(.top, 8)
        }
    }
}

/// Language on its own page.
///
/// "Language" used to be a row on Appearance & notifications that pushed the
/// whole Delivery & voice page -- so tapping it landed you on time, time zone,
/// length, narration, voice and language at once. Two options and a sentence
/// about what they change is all this ever was.
struct ProfileLanguagePage: View {
    @ObservedObject var viewModel: SettingsViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ProfilePage(
            title: "Language",
            subtitle: "What your episodes and news are written and spoken in. The app's own menus are English for now.",
            backTitle: "Back"
        ) {
            VStack(spacing: 0) {
                ForEach(ProfileLanguage.allCases) { language in
                    Button {
                        viewModel.language = language
                        dismiss()
                    } label: {
                        HStack {
                            Text(language.displayName)
                                .font(.system(size: 16))
                                .foregroundStyle(LucakuColor.textPrimary)
                            Spacer()
                            if language == viewModel.language {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(LucakuColor.textPrimary)
                            }
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    ProfileSeparator()
                }
            }
            .padding(.top, 8)
        }
    }
}
