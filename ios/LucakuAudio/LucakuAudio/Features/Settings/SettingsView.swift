import SwiftUI

/// Profile tab, option A "YouTube style" (screens spec 7-8, demo 8.1-8.3, 9.x):
///
///  1. You (identity)
///  2. History carousel of previous episodes, each playable
///  3. Downloads card
///  4. Three rows, each opening its own page: Appearance & notifications,
///     Account & privacy, Help & feedback
///  5. A quiet Sign out, reachable in every load state
///
/// The struct keeps its historical name (`SettingsView`) so `ContentView` does
/// not change. Data comes from GET /api/profile + GET /api/auth/me
/// (`SettingsViewModel`) and GET /api/home (`ProfileStore`, History).
///
/// Sign out must never depend on a Profile loading: an account without one
/// would otherwise have no way out (the session survives reinstall via the
/// Keychain). It lives on the root page, outside any load-state switch.
struct SettingsView: View {
    /// Switches to the Interests tab (used by the "Edit topics" notice action).
    /// TODO: wire from `ContentView` (`SettingsView(onSeeInterests: { selection = .interests })`).
    var onSeeInterests: (() -> Void)?

    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var player: PlayerViewModel
    @StateObject private var viewModel = SettingsViewModel()
    @StateObject private var store = ProfileStore()
    @AppStorage(ProfilePrefs.notifRead) private var readRaw = ""
    @AppStorage(ProfilePrefs.remindOn) private var remindOn = true
    @AppStorage(ProfilePrefs.readyOn) private var readyOn = true
    @AppStorage("appearancePreference") private var appearanceRaw = AppearancePreference.system.rawValue

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    StatusBarFadeAnchor()
                    topBar
                    identity
                    yourEpisodeCard
                    if !store.playableHistory.isEmpty { historySection }
                    downloadsCard
                    rows
                    signOutButton
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24) // mini player + tab bar come from the safe area
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(LucakuColor.bg.ignoresSafeArea())
            .statusBarFade()
            .refreshable { await load() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ProfileRoute.self) { route in
                destination(for: route)
            }
            .task { await load() }
        }
        .tint(LucakuColor.primaryFill)
    }

    // MARK: - Pieces

    /// Bell with an unread badge, top right (opens Notifications).
    private var topBar: some View {
        HStack {
            Spacer()
            NavigationLink(value: ProfileRoute.notifications) {
                Image(systemName: "bell")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(LucakuColor.textPrimary)
                    .frame(width: 44, height: 44)
                    .overlay(alignment: .topTrailing) {
                        if unreadCount > 0 {
                            Text("\(unreadCount)")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 16, minHeight: 16)
                                .background(Capsule().fill(LucakuColor.destructive))
                                .overlay(Capsule().stroke(LucakuColor.bg, lineWidth: 2))
                                .offset(x: -2, y: 4)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(unreadCount > 0 ? "Notifications, \(unreadCount) new" : "Notifications")
        }
        .frame(height: 44)
    }

    private var identity: some View {
        HStack(spacing: 16) {
            Text(initials)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(LucakuColor.textPrimary)
                .frame(width: 72, height: 72)
                .background(Circle().fill(LucakuColor.fill))
            VStack(alignment: .leading, spacing: 3) {
                Text(displayName)
                    .font(.system(size: 26, weight: .bold))
                    .tracking(0.2)
                    .foregroundStyle(LucakuColor.textPrimary)
                    .lineLimit(1)
                Text(viewModel.me?.email ?? " ")
                    .font(.system(size: 15))
                    .foregroundStyle(LucakuColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: ProfileRoute.history) {
                HStack(spacing: 2) {
                    Text("History")
                        .font(.system(size: 22, weight: .bold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Last 2 weeks")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LucakuColor.textSecondary)
                        .padding(.leading, 6)
                }
                .foregroundStyle(LucakuColor.textPrimary)
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .padding(.top, 22)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(store.playableHistory) { episode in
                        historyTile(episode)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
    }

    private func historyTile(_ episode: RecentEpisodeOut) -> some View {
        Button {
            guard let id = episode.episodeId else { return }
            profilePlayEpisode(id: id, coverSeed: episode.headline, session: session, player: player)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                CoverArt(seed: episode.headline ?? "episode", cornerRadius: 8)
                    .frame(width: 128, height: 128)
                    .overlay(alignment: .bottomTrailing) {
                        Text(ProfileFormat.minutesLabel(episode.durationS))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                            .padding(6)
                    }
                Text(episode.headline ?? "Your episode")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LucakuColor.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: 128, alignment: .leading)
                Text(ProfileFormat.dayLabel(episode.date))
                    .font(.system(size: 12))
                    .foregroundStyle(LucakuColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    private var downloadsCard: some View {
        NavigationLink(value: ProfileRoute.downloads) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(LucakuColor.icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Downloads")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(LucakuColor.textPrimary)
                    // TODO(backend): offline downloads are not implemented yet, so the
                    // count is always zero.
                    Text("Listen without data")
                        .font(.system(size: 13))
                        .foregroundStyle(LucakuColor.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(LucakuColor.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.top, 22)
    }

    /// The four settings that decide what tomorrow's episode is: when it
    /// arrives, how long it runs, how it reads, who reads it.
    ///
    /// These used to sit on Interests as a grid of tiles above the topic
    /// list, which left that screen carrying two unrelated jobs at once —
    /// "what goes in" and "how it comes out" — and made it the busiest page
    /// in the app. They belong with the rest of the account, and a page that
    /// edits them already existed here: ProfileRoute.delivery had a
    /// destination and nothing anywhere linked to it, so the whole page was
    /// unreachable. Hence the duplicate on Interests.
    private var yourEpisodeCard: some View {
        NavigationLink(value: ProfileRoute.delivery) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("YOUR EPISODE")
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(0.3)
                        .foregroundStyle(LucakuColor.textSecondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(LucakuColor.textTertiary)
                }
                // What today's episode is doing, which Home used to spell out
                // in three checkbox rows above the news. It belongs on the
                // page you open to ask that question, not on the one you open
                // to read.
                if let status = episodeStatusLine {
                    Text(status)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LucakuColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let progressState {
                    EpisodeProgressDetail(
                        state: progressState,
                        topicsCount: store.banner?.requestsCount ?? 0,
                        eta: store.banner?.eta
                    )
                    Divider().overlay(LucakuColor.borderSoft)
                }
                HStack(spacing: 0) {
                    episodeFact("clock", "Ready at",
                                viewModel.hasDeliveryTime
                                    ? ProfileFormat.time12(viewModel.deliveryTime) : "Not set")
                    episodeFact("timer", "Length",
                                viewModel.maxLengthMinutes.map { "Up to \($0) min" } ?? "No limit")
                    episodeFact("book", "Style", viewModel.narrationStyle.shortLabel)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LucakuColor.surface)
            )
            .padding(.top, 14)
        }
        .buttonStyle(.plain)
    }

    /// One sentence for the banner state. Home's own mapping also folds in
    /// local playback and a generation started from that device; neither is
    /// knowable here, so this reads the backend's state only -- which is the
    /// honest thing for a page that is reporting rather than driving.
    private var episodeStatusLine: String? {
        guard let banner = store.banner else { return nil }
        switch banner.state {
        case "ready":
            return banner.headline ?? "Today's episode is ready."
        case "making":
            if let eta = banner.eta { return "Being made now, ready around \(HomeFormat.shortTime(eta))." }
            return "Being made now."
        case "late":
            return "Running a little long. It will arrive today."
        case "empty_day":
            return "Nothing new today. Your next one arrives tomorrow."
        case "re_entry":
            return "Welcome back. Your next episode is being lined up."
        default:
            return nil
        }
    }

    /// Only the two states that have progress worth showing.
    private var progressState: HomeTopState? {
        switch store.banner?.state {
        case "making": return .onItsWay
        case "late": return .late
        default: return nil
        }
    }

    private func episodeFact(_ symbol: String, _ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LucakuColor.accent)
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(LucakuColor.textSecondary)
            }
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LucakuColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            NavigationLink(value: ProfileRoute.appearance) {
                ProfileRow(
                    symbol: "circle.lefthalf.filled",
                    title: "Appearance & notifications",
                    subtitle: "\(AppearancePreference(rawValue: appearanceRaw)?.displayName ?? "System") mode · notifications \(remindOn || readyOn ? "on" : "off")",
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
            NavigationLink(value: ProfileRoute.language) {
                ProfileRow(
                    symbol: "globe",
                    title: "Language",
                    subtitle: "\(viewModel.language.displayName) · what your episodes and news are written in",
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
            NavigationLink(value: ProfileRoute.account) {
                ProfileRow(
                    symbol: "person.badge.shield.checkmark",
                    title: "Account & privacy",
                    subtitle: "\(viewModel.me?.email ?? "Your account") · password, terms, your data",
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
            NavigationLink(value: ProfileRoute.help) {
                ProfileRow(
                    symbol: "questionmark.circle",
                    title: "Help & feedback",
                    subtitle: "Report a problem or send us feedback",
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 14)
        .overlay(alignment: .top) { ProfileSeparator().padding(.top, 6) }
    }

    private var signOutButton: some View {
        Button {
            Task { await signOut() }
        } label: {
            Text("Sign out")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(LucakuColor.textSecondary)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
    }

    // MARK: - Destinations

    @ViewBuilder
    private func destination(for route: ProfileRoute) -> some View {
        switch route {
        case .history: ProfileHistoryPage(store: store)
        case .downloads: ProfileDownloadsPage()
        case .notifications:
            ProfileNotificationsPage(viewModel: viewModel, store: store, onSeeInterests: onSeeInterests)
        case .notificationSettings:
            ProfileNotificationSettingsPage(viewModel: viewModel, store: store)
        case .appearance: ProfileAppearancePage(viewModel: viewModel)
        case .account: ProfileAccountPage(viewModel: viewModel)
        case .help: ProfileHelpPage()
        case .delivery: DeliverySettingsPage(viewModel: viewModel)
        case .timezone: ProfileTimezonePage(viewModel: viewModel)
        case .maxLength: ProfileMaxLengthPage(viewModel: viewModel)
        case .language: ProfileLanguagePage(viewModel: viewModel)
        }
    }

    // MARK: - Derived

    private var displayName: String {
        let name = viewModel.me?.nombre.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? "You" : name
    }

    private var initials: String {
        let letters = displayName.split(separator: " ").prefix(2).compactMap { $0.first }
        return String(letters).uppercased()
    }

    private var unreadCount: Int {
        let read = Set(readRaw.split(separator: ",").map(String.init))
        var count = 0
        if remindOn && viewModel.hasDeliveryTime && !read.contains("remind") { count += 1 }
        if readyOn && !store.playableHistory.isEmpty && !read.contains("ready") { count += 1 }
        return count
    }

    // MARK: - Actions

    private func load() async {
        guard let token = session.accessToken else { return }
        async let settings: Void = viewModel.load(token: token)
        async let history: Void = store.loadHistory(token: token)
        async let banner: Void = store.loadBanner(token: token)
        _ = await (settings, history, banner)
    }

    private func signOut() async {
        if let token = session.accessToken {
            try? await APIClient.shared.logout(token: token)
        }
        player.reset()
        session.clear()
    }
}

#Preview {
    SettingsView()
        .environmentObject(SessionStore())
        .environmentObject(PlayerViewModel())
}
