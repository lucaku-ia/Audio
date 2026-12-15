import SwiftUI

// MARK: - Your news (3.3 - 3.5, 3.7)

/// "Your news" as `List` sections, not a hand-built stack.
///
/// It used to be a VStack of rows inside Home's ScrollView, each row a Button
/// carrying its own `DragGesture` through `simultaneousGesture`. That could
/// not be made to behave: a simultaneous drag recogniser stops the scroll
/// view cancelling the button's press, so a touch that scrolled still fired
/// the button on lift-off -- the list felt sticky, and flicks landed on
/// stories nobody meant to open. A swipe to the right, which reveals
/// nothing, was indistinguishable from a mis-tap for the same reason.
///
/// `List` + `NavigationLink` + `.swipeActions` is the same interaction with
/// Apple's own touch arbitration behind it. The link matters as much as the
/// list: a `Button` in a list row still fires on lift-off when nothing claims
/// the horizontal pan, which is why a right-swipe kept opening the story even
/// after the drag gesture was removed. A `NavigationLink` goes through the
/// cell's selection instead, and a pan cancels a selection.
struct NewsSectionView: View {
    @ObservedObject var store: NewsStore

    var body: some View {
        if !store.feed.isEmpty {
            Section {
                EmptyView()
            } header: {
                header
            }
            ForEach(store.groups) { group in
                NewsDaySection(group: group, store: store)
            }
        } else if store.isLive {
            // Their topics were quiet today. Show the topics anyway -- that is
            // the promise, and it is the whole point of this screen.
            Section {
                EmptyView()
            } header: {
                header
            }
            NewsQuietDay(topics: store.followedTopicNames)
                .listRowInsets(EdgeInsets(top: 0, leading: LucakuSpacing.sp4,
                                          bottom: LucakuSpacing.sp3, trailing: LucakuSpacing.sp4))
                .listRowBackground(LucakuColor.bg)
                .listRowSeparator(.hidden)
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: LucakuSpacing.sp3) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your news")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(LucakuColor.textPrimary)
                    .textCase(nil)
                Text(subtitle)
                    .font(LucakuTypography.footnote)
                    .foregroundStyle(LucakuColor.textSecondary)
                    .textCase(nil)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if store.unreadCount > 0 {
                Button {
                    withAnimation(LucakuMotion.house) { store.markAllRead() }
                } label: {
                    Text("Mark all read")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LucakuColor.textPrimary)
                        .textCase(nil)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, LucakuSpacing.sp5)
        .padding(.bottom, 4)
        .listRowInsets(EdgeInsets(top: 0, leading: LucakuSpacing.sp4,
                                  bottom: 0, trailing: LucakuSpacing.sp4))
        .listRowBackground(LucakuColor.bg)
        .listRowSeparator(.hidden)
    }

    private var subtitle: String {
        let lead = store.unreadCount > 0 ? "\(store.unreadCount) unread" : "All caught up"
        // Say so when the feed is not in the language that was asked for.
        // Silence here is what made switching to Spanish look like it did
        // nothing: the setting had saved, there just was not any Spanish
        // written for these topics yet.
        if store.servedOtherLanguage {
            return "\(lead) · shown in English until your topics are written in Spanish"
        }
        if store.feed.isEmpty {
            return store.followedTopicNames.isEmpty
                ? "Add a topic and this fills up"
                : "Watching \(store.followedTopicNames.count) topic\(store.followedTopicNames.count == 1 ? "" : "s")"
        }
        return "\(lead) · swipe either way to mark read"
    }
}

// MARK: - The quiet day

/// Shown when the customer's topics produced nothing today.
///
/// Home used to fill this gap by re-asking for the whole feed, so someone
/// following Real Madrid got Fed rates and oil prices under the heading "Your
/// news". That is the one filler a personal research service cannot use: the
/// undifferentiated feed it exists to replace. The fallback is gone from both
/// the app and the server, and this is what stands in its place.
///
/// It leads with the topics themselves rather than the absence. Seeing their
/// own words listed back is the proof that the product understood them; "no
/// news" alone is indistinguishable from a broken app.
struct NewsQuietDay: View {
    let topics: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: LucakuSpacing.sp3) {
            if topics.isEmpty {
                Text("You are not following anything yet.")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LucakuColor.textPrimary)
                Text("Add a topic and your news starts arriving here.")
                    .font(LucakuTypography.footnote)
                    .foregroundStyle(LucakuColor.textSecondary)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(topics, id: \.self) { topic in
                        Text(topic)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(LucakuColor.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                Capsule().fill(LucakuColor.accentTint)
                            )
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nothing new on these yet today.")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LucakuColor.textPrimary)
                    Text("We keep looking through the day, and your episode covers whatever lands.")
                        .font(LucakuTypography.footnote)
                        .foregroundStyle(LucakuColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(LucakuSpacing.sp4)
        .background(
            RoundedRectangle(cornerRadius: LucakuRadius.card, style: .continuous)
                .fill(LucakuColor.surface)
        )
        .accessibilityElement(children: .combine)
    }
}

/// One day of stories: a pinned header and its rows, as a real `Section` so
/// the list owns the scrolling.
private struct NewsDaySection: View {
    let group: NewsDayGroup
    @ObservedObject var store: NewsStore

    private var isOpen: Bool { !store.collapsedDays.contains(group.dayOffset) }
    private var isExpanded: Bool { store.expandedDays.contains(group.dayOffset) }
    private var visible: [NewsStory] {
        isExpanded ? group.stories : Array(group.stories.prefix(NewsStore.storiesPerDay))
    }
    private var hiddenCount: Int { max(0, group.stories.count - NewsStore.storiesPerDay) }

    var body: some View {
        Section {
            if isOpen {
                ForEach(visible) { story in
                    let read = store.isRead(story)
                    NewsRowView(story: story, isRead: read)
                        .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: LucakuSpacing.sp4))
                        .listRowBackground(LucakuColor.bg)
                        // Both edges, and the leading one is not decoration:
                        // a list row still turns a horizontal pan into a tap
                        // when that edge has no action, which is what kept
                        // opening the story on a right-swipe. Declaring an
                        // action makes the system's own swipe recogniser
                        // claim the gesture instead. Read/unread on the
                        // leading edge is also what Mail does.
                        //
                        // No full swipe on the leading edge: a right-swipe is
                        // usually a mis-swipe, so it reveals the button and
                        // waits rather than acting on its own.
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            readButton(for: story, isRead: read)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            readButton(for: story, isRead: read)
                        }
                }
                if hiddenCount > 0 {
                    Button {
                        withAnimation(LucakuMotion.house) { store.toggleExpanded(group.dayOffset) }
                    } label: {
                        HStack(spacing: 2) {
                            Text(isExpanded ? "Show less" : "Show \(hiddenCount) more")
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LucakuColor.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 0, leading: LucakuSpacing.sp4, bottom: 0, trailing: LucakuSpacing.sp4))
                    .listRowBackground(LucakuColor.bg)
                }
            }
        } header: {
            dayHeader
        }
    }

    private func readButton(for story: NewsStory, isRead: Bool) -> some View {
        Button {
            withAnimation(LucakuMotion.house) { store.toggleRead(story) }
        } label: {
            Label(isRead ? "Unread" : "Read",
                  systemImage: isRead ? "envelope.badge" : "envelope.open")
        }
        .tint(isRead ? LucakuColor.textTertiary : LucakuColor.textSecondary)
    }

    private var dayHeader: some View {
        Button {
            withAnimation(LucakuMotion.house) { store.toggleCollapsed(group.dayOffset) }
        } label: {
            HStack(spacing: LucakuSpacing.sp3) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(NewsStory.dayLabel(offset: group.dayOffset))
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(LucakuColor.textPrimary)
                            .lineLimit(1)
                        if group.dayOffset == 0 {
                            Text("Today")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(LucakuColor.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(LucakuColor.fill))
                        }
                    }
                    let unread = store.unreadCount(in: group)
                    Text("\(group.stories.count) stor\(group.stories.count == 1 ? "y" : "ies") · \(unread > 0 ? "\(unread) unread" : "all read")")
                        .font(.system(size: 12))
                        .foregroundStyle(LucakuColor.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LucakuColor.textTertiary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .frame(width: 44, height: 44)
            }
            .textCase(nil)
            .padding(.leading, LucakuSpacing.sp4)
            .padding(.trailing, LucakuSpacing.sp2)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        // A plain list pins its section headers, and an unstyled pinned
        // header picks up the system's own grey material -- a band sliding
        // over the page in a colour nothing else on the screen uses. Painting
        // it `bg` makes the day label pin against the page itself, and hiding
        // its separator keeps the only hairlines on the screen between
        // stories, where they mean "next story".
        .listRowBackground(LucakuColor.bg)
        .listRowSeparator(.hidden)
        .accessibilityHint(isOpen ? "Collapses this day" : "Expands this day")
    }
}

// MARK: - Story row

/// A story row: 72 pt thumbnail, category pill and time, 2-line title, 3-line
/// summary, an unread dot. It owns no gestures -- the enclosing `List` owns
/// the tap and the swipe.
struct NewsRowView: View {
    let story: NewsStory
    let isRead: Bool

    var body: some View {
        // A link, not a Button: see NewsSectionView. NewsDetailView marks the
        // story read when it appears, so opening it needs no callback here.
        NavigationLink(value: story) { rowContent }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(isRead ? "" : "Unread. ")\(story.category.label). \(story.title)")
    }

    private var rowContent: some View {
        HStack(alignment: .top, spacing: LucakuSpacing.sp3) {
            CoverArt(seed: story.title + story.category.rawValue, cornerRadius: 8, glyph: story.category.symbol)
                .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(story.category.label)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(LucakuColor.textSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(LucakuColor.fill))
                    Text(story.timeLabel)
                        .font(.system(size: 12))
                        .foregroundStyle(LucakuColor.textTertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
                Text(story.title)
                    .font(.system(size: 16, weight: isRead ? .medium : .bold))
                    .foregroundStyle(isRead ? LucakuColor.textSecondary : LucakuColor.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                // Three lines, not two: the summary is a whole sentence
                // (<=110 chars) rather than a 70-char fragment, and clipping
                // it here would put back the trailing-off this removed.
                Text(story.summary)
                    .font(.system(size: 14))
                    .foregroundStyle(LucakuColor.textSecondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .padding(.leading, 8)
        .overlay(alignment: .topLeading) {
            Circle()
                .fill(LucakuColor.primaryFill)
                .frame(width: 9, height: 9)
                .padding(.top, 44)
                .padding(.leading, -7)
                .opacity(isRead ? 0 : 1)
        }
        .contentShape(Rectangle())
    }
}


// MARK: - News story (3.6)

struct NewsDetailView: View {
    let story: NewsStory
    @ObservedObject var store: NewsStore
    @EnvironmentObject private var playerViewModel: PlayerViewModel

    @State private var showFeedback = false
    @State private var toast: String?
    @State private var showReported = false
    @State private var showShare = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CoverArt(seed: story.title + story.category.rawValue, cornerRadius: LucakuRadius.card, glyph: story.category.symbol)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16 / 9, contentMode: .fit)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(story.category.label)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(LucakuColor.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(LucakuColor.fill))
                        Text("\(story.dayOffset == 0 ? "Today" : story.dayLabel) · \(story.timeLabel) · \(story.readMinutes) min read")
                            .font(LucakuTypography.footnote)
                            .foregroundStyle(LucakuColor.textSecondary)
                            .lineLimit(1)
                    }
                    Text(story.title)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(LucakuColor.textPrimary)
                    Text(story.summary)
                        .font(.system(size: 17))
                        .foregroundStyle(LucakuColor.textSecondary)
                }

                // "The short version" -- a bulleted restatement -- used to sit
                // here between the summary and the story. The story is already
                // short, so it summarised something the reader could finish in
                // the time it took to read the summary of it.

                VStack(alignment: .leading, spacing: 14) {
                    ForEach(story.body, id: \.self) { paragraph in
                        Text(paragraph)
                            .font(.system(size: 17))
                            .lineSpacing(5)
                            .foregroundStyle(LucakuColor.textPrimary)
                    }
                }

                HStack(spacing: 12) {
                    Image(systemName: "bookmark")
                        .font(.system(size: 18))
                        .foregroundStyle(LucakuColor.textSecondary)
                    Text("Because you follow \(story.category.label)")
                        .font(.system(size: 14))
                        .foregroundStyle(LucakuColor.textSecondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LucakuColor.surface))

                Text("Sources: \(story.sources). Summarised and written by Lucaku.")
                    .font(LucakuTypography.footnote)
                    .foregroundStyle(LucakuColor.textTertiary)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Was this useful?")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LucakuColor.textPrimary)
                    FeedbackChips(
                        isUseful: store.rating(for: story) == .up,
                        isNotQuite: store.rating(for: story) == .down,
                        onUseful: { store.setRating(store.rating(for: story) == .up ? nil : .up, for: story) },
                        onNotQuite: {
                            if store.rating(for: story) == .down {
                                store.setRating(nil, for: story)
                            } else {
                                showFeedback = true
                            }
                        }
                    )
                }
                .padding(.top, 4)

                moreFromDay
            }
            .padding(.horizontal, LucakuSpacing.sp4)
            .padding(.top, LucakuSpacing.sp4)
            // The mini player is a tab-bar accessory, so its height is
            // already in this scroll view's safe area.
            .padding(.bottom, LucakuSpacing.sp8)
        }
        .background(LucakuColor.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .tint(LucakuColor.primaryFill)
        .onAppear { store.markRead(story) } // 3.7: opening clears the dot
        .task { await store.loadFeedback(for: story) }
        .sheet(isPresented: $showFeedback) {
            FeedbackSheet(
                subject: story.title,
                onSend: { options, text in
                    store.submitFeedback(options: options, suggestion: text, for: story)
                    showToast("Thanks. Lucaku will use this to write your news.")
                },
                onReport: {
                    store.reportProblem(for: story)
                    showReported = true
                }
            )
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showShare = true } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share this story")
            }
        }
        .sheet(isPresented: $showShare) {
            ShareSheetView(storyTitle: story.title,
                           listenLength: "\(story.readMinutes) min read",
                           firstName: "")
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .alert("Problem reported", isPresented: $showReported) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("We opened a ticket for this story. Thanks for helping us get it right.")
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LucakuColor.onPrimaryFill)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(LucakuColor.primaryFill))
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    /// The rest of the same day, so finishing one story offers the next
    /// instead of a dead end. Read stories are included but drawn quieter —
    /// the point is the day's shape, not an inbox.
    @ViewBuilder private var moreFromDay: some View {
        let siblings = store.groups
            .first { $0.dayOffset == story.dayOffset }?
            .stories.filter { $0.id != story.id } ?? []

        if !siblings.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("More from \(story.dayOffset == 0 ? "today" : story.dayLabel)")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(0.3)
                    .textCase(.uppercase)
                    .foregroundStyle(LucakuColor.textSecondary)
                    .padding(.bottom, 8)

                ForEach(Array(siblings.enumerated()), id: \.element.id) { index, sibling in
                    if index > 0 {
                        Rectangle().fill(LucakuColor.borderSoft).frame(height: 0.5)
                    }
                    NavigationLink(value: sibling) {
                        HStack(alignment: .top, spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(LucakuColor.fill)
                                Image(systemName: sibling.category.symbol)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(LucakuColor.textSecondary)
                            }
                            .frame(width: 34, height: 34)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(sibling.category.label.uppercased())
                                    .font(.system(size: 11, weight: .semibold))
                                    .tracking(0.4)
                                    .foregroundStyle(LucakuColor.textTertiary)
                                Text(sibling.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(LucakuColor.textPrimary)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(3)
                            }
                            Spacer(minLength: 0)
                        }
                        .opacity(store.isRead(sibling) ? 0.55 : 1)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 26)
        }
    }

    private func showToast(_ text: String) {
        withAnimation(LucakuMotion.house) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation(LucakuMotion.house) { toast = nil }
        }
    }
}
