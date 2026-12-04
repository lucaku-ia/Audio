import SwiftUI

// MARK: - Your news (3.3 - 3.5, 3.7)

/// "Your news": header, then one collapsible card per day (newest day first).
struct NewsSectionView: View {
    @ObservedObject var store: NewsStore
    var onOpen: (NewsStory) -> Void

    var body: some View {
        if !store.feed.isEmpty {
            VStack(alignment: .leading, spacing: LucakuSpacing.sp6) {
                header
                ForEach(store.groups) { group in
                    NewsDayCard(group: group, store: store, onOpen: onOpen)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: LucakuSpacing.sp3) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your news")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(LucakuColor.textPrimary)
                Text(subtitle)
                    .font(LucakuTypography.footnote)
                    .foregroundStyle(LucakuColor.textSecondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if store.unreadCount > 0 {
                Button {
                    withAnimation(LucakuMotion.house) { store.markAllRead() }
                } label: {
                    Text("Mark all read")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LucakuColor.textPrimary)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var subtitle: String {
        let lead = store.unreadCount > 0 ? "\(store.unreadCount) unread" : "All caught up"
        return "\(lead) · newest day first · swipe left to mark read or unread"
    }
}

private struct NewsDayCard: View {
    let group: NewsDayGroup
    @ObservedObject var store: NewsStore
    var onOpen: (NewsStory) -> Void

    private var isOpen: Bool { !store.collapsedDays.contains(group.dayOffset) }
    private var isExpanded: Bool { store.expandedDays.contains(group.dayOffset) }
    private var visible: [NewsStory] {
        isExpanded ? group.stories : Array(group.stories.prefix(NewsStore.storiesPerDay))
    }
    private var hiddenCount: Int { max(0, group.stories.count - NewsStore.storiesPerDay) }

    var body: some View {
        VStack(spacing: 0) {
            dayHeader
            if isOpen {
                ForEach(visible) { story in
                    Divider().overlay(LucakuColor.borderSoft)
                    NewsRowView(
                        story: story,
                        isRead: store.isRead(story),
                        onOpen: { onOpen(story) },
                        onToggleRead: { withAnimation(LucakuMotion.house) { store.toggleRead(story) } }
                    )
                }
                if hiddenCount > 0 {
                    Divider().overlay(LucakuColor.borderSoft)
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
                        .padding(.horizontal, LucakuSpacing.sp4)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .background(LucakuColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: LucakuRadius.card, style: .continuous))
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
                    Text("\(group.stories.count) stories · \(unread > 0 ? "\(unread) unread" : "all read")")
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
            .padding(.leading, LucakuSpacing.sp4)
            .padding(.trailing, LucakuSpacing.sp2)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen ? "Collapses this day" : "Expands this day")
    }
}

// MARK: - Story row

/// A story row: 72 pt thumbnail, category pill and time, 2-line title, 2-line
/// summary, an unread dot, and a swipe-left action that toggles read / unread.
struct NewsRowView: View {
    let story: NewsStory
    let isRead: Bool
    var onOpen: () -> Void
    var onToggleRead: () -> Void

    @State private var dx: CGFloat = 0
    @State private var tracking = false
    /// True from the moment a drag is recognised until shortly after it
    /// ends. SwiftUI delivers the button's tap on touch-up even when the
    /// finger has travelled, so without this a swipe in either direction
    /// opened the story: swiping right, where there is nothing to reveal,
    /// looked exactly like a mis-tap.
    @State private var swiping = false
    /// Set when the first movement of a touch is mostly vertical. That touch
    /// then belongs to the scroll view and this gesture ignores the rest of
    /// it, instead of re-testing every frame and grabbing the list halfway
    /// through a flick.
    @State private var scrolling = false

    var body: some View {
        ZStack(alignment: .trailing) {
            swipeBackground
            Button {
                guard !swiping else { return }
                onOpen()
            } label: { rowContent }
                .buttonStyle(.plain)
                .background(LucakuColor.surface)
                .offset(x: dx)
                .simultaneousGesture(swipe)
        }
        .clipped()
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
                // Three lines, not two: the summary is now a whole sentence
                // (<=110 chars) rather than a 70-char fragment, and clipping
                // it here would put back the trailing-off this was meant to
                // remove.
                Text(story.summary)
                    .font(.system(size: 14))
                    .foregroundStyle(LucakuColor.textSecondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .padding(.leading, 22)
        .padding(.trailing, LucakuSpacing.sp4)
        .overlay(alignment: .topLeading) {
            Circle()
                .fill(LucakuColor.primaryFill)
                .frame(width: 9, height: 9)
                .padding(.leading, 7)
                .padding(.top, 44)
                .opacity(isRead ? 0 : 1)
        }
        .contentShape(Rectangle())
    }

    private var swipeBackground: some View {
        HStack(spacing: 6) {
            Image(systemName: isRead ? "envelope.badge" : "envelope.open")
                .font(.system(size: 17, weight: .semibold))
            Text(isRead ? "Mark unread" : "Mark read")
                .font(.system(size: 13, weight: .bold))
        }
        .foregroundStyle(Color.white)
        .padding(.trailing, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .background(isRead ? Color(red: 0x63 / 255, green: 0x63 / 255, blue: 0x66 / 255) : Color(red: 0x48 / 255, green: 0x48 / 255, blue: 0x4A / 255))
        .opacity(min(1, Double(-dx) / 60))
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                guard !scrolling else { return }
                if !tracking {
                    // Decide once, on the first movement that clears the
                    // threshold, and stand down for the rest of this touch if
                    // it was a scroll. Re-deciding every frame let a vertical
                    // flick turn into a swipe partway down the screen.
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else {
                        scrolling = true
                        return
                    }
                    tracking = true
                    swiping = true
                }
                dx = max(-130, min(0, value.translation.width))
            }
            .onEnded { _ in
                let commit = tracking && dx < -70
                tracking = false
                scrolling = false
                withAnimation(.easeOut(duration: 0.25)) { dx = 0 }
                if commit { onToggleRead() }
                // Cleared after the button has had its chance to fire, so the
                // tap that ends a swipe is swallowed rather than opening the
                // story.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    swiping = false
                }
            }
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
