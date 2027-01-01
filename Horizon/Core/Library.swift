import Foundation
import Observation
import SwiftData

/// Owns every change to feeds and stories. Refreshing is in Library+Refresh.swift,
/// and full stories are in Library+FullText.swift.
@MainActor
@Observable
final class Library {
    /// A short message at the bottom of the screen, which may offer to undo.
    struct Notice: Identifiable {
        let id = UUID()
        var text: String
        var undo: (() -> Void)?
    }

    /// New stories of a feed the reader wants to hear about.
    struct News: Equatable {
        var feedTitle: String
        var titles: [String]
        var firstUID: String
    }

    var isRefreshing = false
    /// Goes up after each refresh, so pictures that failed are tried again.
    private(set) var pictureRound = 0
    private(set) var counts = LibraryCounts()
    var notice: Notice?

    @ObservationIgnored let context: ModelContext
    /// Held on to here, because the context doesn't keep it alive.
    @ObservationIgnored let container: ModelContainer
    /// The story on screen, which must not be tidied away.
    @ObservationIgnored var openStory: String?
    @ObservationIgnored var lastRefresh: Date?
    @ObservationIgnored var refreshing: Task<Void, Never>?
    @ObservationIgnored var news: [News] = []
    /// Set during a background refresh, to tell of new stories as soon as they're stored.
    @ObservationIgnored var announce: (@MainActor (News) -> Void)?
    /// The last hidden page load in line, so they happen one at a time.
    @ObservationIgnored var quietQueue: Task<Void, Never>?
    @ObservationIgnored private var counting: Task<Void, Never>?
    /// Stories whose page had nothing more than the feed, this launch.
    @ObservationIgnored var nothingMore: Set<String> = []
    @ObservationIgnored var loading: [String: Task<FullStory, Never>] = [:]
    /// Saved stories already looked at for offline reading, this launch.
    @ObservationIgnored var keptOffline: Set<String> = []

    init(container: ModelContainer) {
        self.container = container
        context = container.mainContext
    }

    func save() { try? context.save() }

    // MARK: Feeds

    var feeds: [Feed] { (try? context.fetch(FetchDescriptor<Feed>(sortBy: [SortDescriptor(\.title)]))) ?? [] }

    func feed(at url: String) -> Feed? {
        try? context.fetch(FetchDescriptor<Feed>(predicate: #Predicate { $0.url == url })).first
    }

    @discardableResult
    func subscribe(to found: FoundFeed, folder: String) -> Feed {
        let url = found.url.absoluteString
        if let existing = feed(at: url) { return existing }
        let feed = Feed(url: url, title: found.feed.title, siteURL: found.feed.siteURL, folder: folder)
        context.insert(feed)
        merge(found.feed, into: feed)
        feed.lastRefreshed = .now
        save()
        contentChanged()
        return feed
    }

    /// Adds exactly the feed at this address. Looking around for another one, as
    /// `discover` does, could follow the wrong thing on sites that have many.
    func subscribe(to choice: StarterFeed) async throws {
        guard !feeds.contains(where: { choice.matches($0.url) }) else { return }
        var found: FoundFeed
        do {
            found = try await FeedClient.exact(choice.url)
        } catch {
            guard let site = choice.site, !(error is URLError) else { throw error }
            found = try await FeedClient.discover(site)
        }
        guard !feeds.contains(where: { choice.matches($0.url) }) else { return }
        // Under its own name, so team and league tell apart in lists.
        found.feed.title = choice.title
        subscribe(to: found, folder: choice.folder)
    }

    /// Returns how many feeds were new.
    @discardableResult
    func importFeeds(_ entries: [OPML.Entry]) -> Int {
        var known = Set(feeds.map(\.url))
        var added = 0
        for entry in entries {
            // Lists may use feed:// or leave the scheme out, which can't be fetched as is.
            guard let url = FeedClient.normalize(entry.url)?.absoluteString, known.insert(url).inserted else { continue }
            context.insert(Feed(url: url, title: entry.title, siteURL: entry.siteURL, folder: entry.folder))
            added += 1
        }
        save()
        return added
    }

    /// Feeds sent from another app's share button since Horizon was last open.
    func importSharedFeeds() -> Bool {
        let waiting = SharedFeed.takeAll()
        guard !waiting.isEmpty else { return false }
        let added = importFeeds(waiting.map { .init(title: $0.title, url: $0.url, siteURL: $0.siteURL, folder: "") })
        if added > 0 { notice = Notice(text: added == 1 ? "Added \(waiting[0].title)" : "Added \(added) feeds") }
        return added > 0
    }

    func exportFeeds() -> String {
        OPML.write(feeds.map { .init(title: $0.title, url: $0.url, siteURL: $0.siteURL, folder: $0.folder) })
    }

    func rename(_ feed: Feed, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        feed.title = title
        for article in feed.articles ?? [] { article.feedTitle = title }
        save()
    }

    func move(_ feed: Feed, to folder: String) {
        feed.folder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    func retryPictures() { pictureRound += 1 }

    /// Saved and highlighted stories outlive the feed they came from.
    func unsubscribe(_ feed: Feed) {
        for article in feed.articles ?? [] where article.isKept {
            article.feed = nil
            // Still under Saved, but no longer news.
            article.set(\.isRead, to: true)
        }
        save()
        context.delete(feed)
        save()
        contentChanged()
    }

    // MARK: Stories

    func article(_ uid: String) -> Article? {
        try? context.fetch(FetchDescriptor<Article>(predicate: #Predicate { $0.uid == uid })).first
    }

    func markRead(_ articles: [Article], _ read: Bool = true) {
        for article in withCopies(articles) { article.set(\.isRead, to: read) }
        save()
        updateCounts()
    }

    /// Marks a whole list, and offers to take it back.
    func markAllRead(_ articles: [Article]) {
        let unread = articles.filter { !$0.isRead }
        guard !unread.isEmpty else { return }
        let uids = withCopies(unread).filter { !$0.isRead }.map(\.uid)
        markRead(unread)
        Task { await WidgetFeed.publish(self) }
        let count = unread.oncePerStory.count
        notice = Notice(text: "\(count) \(count == 1 ? "story" : "stories") marked as read") { [weak self] in
            guard let self else { return }
            let filter = #Predicate<Article> { uids.contains($0.uid) }
            for article in (try? context.fetch(FetchDescriptor<Article>.list(filter))) ?? [] { article.set(\.isRead, to: false) }
            save()
            updateCounts()
        }
    }

    func toggleSaved(_ article: Article) {
        let saved = !article.isSaved
        for copy in withCopies([article]) {
            copy.set(\.isSaved, to: saved)
            copy.savedAt = saved ? .now : nil
        }
        save()
        if saved { keepOffline(article) } else { forgetOffline(article) }
    }

    /// The stories, plus the same ones in other feeds.
    private func withCopies(_ articles: [Article]) -> [Article] {
        let keys = articles.map(\.story).filter { !$0.isEmpty }
        let others = (try? context.fetch(FetchDescriptor<Article>.list(#Predicate<Article> { keys.contains($0.story) }))) ?? []
        return articles + others
    }

    /// Removes stories whose time is up, and those left behind by removed feeds.
    func tidy(_ expired: [String]) {
        let filter = #Predicate<Article> { expired.contains($0.uid) || $0.feed == nil }
        for article in (try? context.fetch(FetchDescriptor<Article>.list(filter))) ?? []
        where article.uid != openStory {
            if !article.isKept {
                context.delete(article)
            } else if article.feed == nil {
                article.set(\.isRead, to: true)
            }
        }
    }

    // MARK: Highlights

    func highlight(_ article: Article, quote: String, occurrence: Int) {
        let uid = article.uid
        let same = FetchDescriptor<Highlight>(predicate: #Predicate {
            $0.articleUID == uid && $0.quote == quote && $0.occurrence == occurrence
        })
        guard (try? context.fetchCount(same)) == 0 else { return }
        context.insert(Highlight(article: article, quote: quote, occurrence: occurrence))
        article.set(\.hasHighlights, to: true)
        save()
    }

    func remove(_ highlight: Highlight) {
        let uid = highlight.articleUID
        context.delete(highlight)
        save()
        let left = try? context.fetchCount(FetchDescriptor<Highlight>(predicate: #Predicate { $0.articleUID == uid }))
        if left == 0, let article = article(uid) { article.set(\.hasHighlights, to: false) }
        save()
    }

    // MARK: Muted words

    func setMuted(_ words: [String]) {
        Mute.saved = words
        save()
        Task { await updateMuted() }
    }

    func updateMuted() async {
        let changes = await FeedPlanner.make(container).changes(for: Mute(Mute.saved))
        for (uids, isMuted) in [(changes.hide, true), (changes.show, false)] where !uids.isEmpty {
            let filter = #Predicate<Article> { uids.contains($0.uid) }
            for article in (try? context.fetch(FetchDescriptor<Article>(predicate: filter))) ?? [] { article.set(\.isMuted, to: isMuted) }
        }
        save()
        contentChanged()
    }

    // MARK: Counts

    /// After stories came or went.
    func contentChanged() {
        updateCounts()
        FeedIcons.shared.load(feeds)
    }

    func updateCounts() {
        counting?.cancel()
        let container = container
        counting = Task {
            // Several changes often come at once.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let new = await Task.detached(priority: .userInitiated) { LibraryCounts.make(in: container) }.value
            if !Task.isCancelled, new != counts { counts = new }
        }
    }
}
