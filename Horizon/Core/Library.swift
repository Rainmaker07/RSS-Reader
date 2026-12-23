import Foundation
import Observation
import SwiftData

/// Owns every change to feeds and stories.
@MainActor
@Observable
final class Library {
    private(set) var isRefreshing = false
    @ObservationIgnored let context: ModelContext
    @ObservationIgnored private var lastRefresh: Date?
    /// Stories whose page had nothing more than the feed, this launch.
    @ObservationIgnored private var nothingMore: Set<String> = []

    init(context: ModelContext) { self.context = context }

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
        return feed
    }

    /// Returns how many feeds were new.
    func importFeeds(_ entries: [OPML.Entry]) -> Int {
        var known = Set(feeds.map(\.url))
        var added = 0
        for entry in entries where FeedClient.normalize(entry.url) != nil && known.insert(entry.url).inserted {
            context.insert(Feed(url: entry.url, title: entry.title, siteURL: entry.siteURL, folder: entry.folder))
            added += 1
        }
        save()
        return added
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

    /// Saved stories outlive the feed they came from.
    func unsubscribe(_ feed: Feed) {
        for article in feed.articles ?? [] where article.isSaved { article.feed = nil }
        save()
        context.delete(feed)
        save()
    }

    func markRead(_ articles: [Article], _ read: Bool = true) {
        for article in articles where article.isRead != read { article.isRead = read }
        save()
    }

    func toggleSaved(_ article: Article) {
        article.isSaved.toggle()
        save()
    }

    /// `again` reloads the page, for after signing in.
    func loadFullText(for article: Article, again: Bool = false) async {
        let uid = article.uid
        guard again || (article.fullHTML == nil && !nothingMore.contains(uid)),
              let link = article.linkURL,
              FullText.shouldFetch(link: link, feedWords: article.words, siteURL: article.feed?.siteURL ?? article.feedURL)
        else { return }
        let full = await PageLoader.article(at: link)
        // The story may have been removed while its page loaded.
        guard !Task.isCancelled, article.modelContext != nil, !article.isDeleted, let full else { return }
        apply(full, to: article)
    }

    func apply(_ full: FullArticle, to article: Article) {
        guard FullText.isFuller(words: full.words, than: article.words), full.words > article.fullWords else {
            nothingMore.insert(article.uid)
            return
        }
        article.fullHTML = full.html
        article.fullWords = full.words
        save()
    }

    func refreshIfStale() async {
        if let lastRefresh, Date.now.timeIntervalSince(lastRefresh) < 15 * 60 { return }
        await refreshAll()
    }

    func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        // Plain tasks, not a task group: build 9 crashed inside Swift's TaskGroup
        // on iOS 27.2 while refreshing.
        let queue = RefreshQueue(feeds.compactMap { feed in
            URL(string: feed.url).map { .init(url: $0, key: feed.url, etag: feed.etag, lastModified: feed.lastModified) }
        })
        let workers = (0..<6).map { _ in
            Task {
                while let job = queue.next() {
                    let result: Swift.Result<FeedClient.Result, Error>
                    do {
                        result = .success(try await FeedClient.refresh(job.url, etag: job.etag, lastModified: job.lastModified))
                    } catch {
                        result = .failure(error)
                    }
                    apply(result, to: job.key)
                }
            }
        }
        for worker in workers { await worker.value }
        lastRefresh = .now
        save()
    }

    private func apply(_ result: Swift.Result<FeedClient.Result, Error>, to key: String) {
        // The feed may have been removed while its request was in flight.
        guard let feed = feed(at: key) else { return }
        switch result {
        case .success(.unchanged):
            feed.lastError = nil
            feed.lastRefreshed = .now
        case .success(.fresh(let parsed, let etag, let lastModified)):
            merge(parsed, into: feed)
            feed.etag = etag
            feed.lastModified = lastModified
            feed.lastError = nil
            feed.lastRefreshed = .now
        case .failure(let error):
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            feed.lastError = error.localizedDescription
        }
    }

    /// Adds new stories and updates changed ones without touching read or saved state.
    func merge(_ parsed: ParsedFeed, into feed: Feed, now: Date = .now) {
        let key = feed.url
        let isFirst = feed.lastRefreshed == nil
        let stored = (try? context.fetch(FetchDescriptor<Article>(predicate: #Predicate { $0.feedURL == key }))) ?? []
        var known = Dictionary(stored.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        if feed.siteURL == nil { feed.siteURL = parsed.siteURL }

        // The identifier can change while the story stays the same.
        func story(_ link: String?, _ title: String) -> String? { link.map { $0 + "|" + title } }
        let byStory = Dictionary(stored.compactMap { a in story(a.link, a.title).map { ($0, a) } }, uniquingKeysWith: { a, _ in a })

        var current = Set<String>()
        for item in parsed.items {
            let uid = key + "|" + item.id
            guard current.insert(uid).inserted else { continue }
            let article: Article
            if let existing = known[uid] {
                article = existing
            } else if let same = story(item.link, item.title).flatMap({ byStory[$0] }) {
                current.insert(same.uid)
                article = same
            } else {
                article = Article(uid: uid, feedURL: key, published: min(item.published ?? now, now))
                // A new feed shouldn't arrive with years of unread stories.
                article.isRead = isFirst && now.timeIntervalSince(article.published) > 14 * 86_400
                context.insert(article)
                known[uid] = article
            }
            if article.feed == nil { article.feed = feed }
            article.feedTitle = feed.title
            article.title = item.title
            article.author = item.author
            article.link = item.link
            article.image = item.image
            article.imageWidth = item.imageWidth
            if article.html != item.html || article.text.isEmpty {
                article.html = item.html
                article.text = HTMLText.plain(item.html)
                article.words = HTMLText.wordCount(article.text)
                article.fullHTML = nil
                article.fullWords = 0
            }
        }
        // Tidy up old read stories, but only once the publisher has dropped them,
        // or they would come back as unread.
        for article in stored where article.isRead && !article.isSaved && !current.contains(article.uid)
            && now.timeIntervalSince(article.published) > 60 * 86_400 {
            context.delete(article)
        }
    }

    private func save() { try? context.save() }
}

/// Feeds still waiting to be fetched.
@MainActor
private final class RefreshQueue {
    struct Job: Sendable { var url: URL; var key: String; var etag: String?; var lastModified: String? }
    private var jobs: [Job]
    init(_ jobs: [Job]) { self.jobs = jobs }
    func next() -> Job? { jobs.popLast() }
}
