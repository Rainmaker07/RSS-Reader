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
    @ObservationIgnored private var refreshing: Task<Void, Never>?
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
        for article in withCopies(articles) { article.set(\.isRead, to: read) }
        save()
    }

    func toggleSaved(_ article: Article) {
        let saved = !article.isSaved
        for copy in withCopies([article]) { copy.set(\.isSaved, to: saved) }
        save()
    }

    /// The stories, plus the same ones in other feeds.
    private func withCopies(_ articles: [Article]) -> [Article] {
        let keys = articles.map(\.story).filter { !$0.isEmpty }
        let others = (try? context.fetch(FetchDescriptor<Article>.list(#Predicate<Article> { keys.contains($0.story) }))) ?? []
        return articles + others
    }

    /// Stories stored by older builds have no key, or one made by older rules.
    private func updateStoryKeys() {
        let setting = "storyKeyVersion"
        guard UserDefaults.standard.integer(forKey: setting) < Article.storyKeyVersion,
              let all = try? context.fetch(FetchDescriptor<Article>.list()) else { return }
        for article in all { article.set(\.story, to: Article.storyKey(link: article.link) ?? article.uid) }
        save()
        UserDefaults.standard.set(Article.storyKeyVersion, forKey: setting)
    }

    /// `again` reloads the page, for after signing in.
    func loadFullText(for article: Article, again: Bool = false) async {
        let uid = article.uid
        guard let link = article.linkURL,
              FullText.shouldFetch(link: link, feedWords: article.words, siteURL: article.feed?.siteURL ?? article.feedURL)
        else {
            article.dropFullStory()
            return
        }
        // Signing in can open up more than this one story.
        if again { nothingMore.removeAll() }
        let isCurrent = article.fullHTML != nil && article.fullVersion == FullText.version
        guard again || (!isCurrent && !nothingMore.contains(uid)) else { return }
        let full = await PageLoader.article(at: link, feed: article.html, title: article.title)
        // The story may have been removed while its page loaded.
        guard !Task.isCancelled, article.modelContext != nil, !article.isDeleted, let full else { return }
        apply(full, to: article)
    }

    func apply(_ full: FullArticle, to article: Article) {
        let isOutdated = article.fullVersion != FullText.version
        let teaser = article.title + " " + article.text.prefix(400)
        guard FullText.isFuller(words: full.words, than: article.words), isOutdated || full.words > article.fullWords,
              FullText.isAbout(teaser, page: full.page ?? HTMLText.plain(full.html)) else {
            nothingMore.insert(article.uid)
            // An older, messier copy is worse than what the feed sent.
            if isOutdated { article.dropFullStory() }
            return
        }
        article.fullHTML = full.html
        article.fullWords = full.words
        article.fullImage = full.image
        article.fullVersion = FullText.version
        save()
    }

    func refreshIfStale() async {
        if let lastRefresh, Date.now.timeIntervalSince(lastRefresh) < 15 * 60 { return }
        await refreshAll()
    }

    /// Joins a refresh that is already running, so pulling down waits for it.
    func refreshAll() async {
        if let refreshing { return await refreshing.value }
        isRefreshing = true
        let task = Task {
            await refreshFeeds()
            refreshing = nil
            isRefreshing = false
        }
        refreshing = task
        await task.value
    }

    private func refreshFeeds() async {
        updateStoryKeys()

        // Goes round again for feeds that were added while this was running.
        var tried = Set<String>()
        var reachedAny = false
        while true {
            let jobs: [RefreshQueue.Job] = feeds.filter { tried.insert($0.url).inserted }.compactMap { feed in
                URL(string: feed.url).map { .init(url: $0, key: feed.url, etag: feed.etag, lastModified: feed.lastModified) }
            }
            if jobs.isEmpty { break }
            // Plain tasks, not a task group: build 9 crashed inside Swift's TaskGroup
            // on iOS 27.2 while refreshing.
            let queue = RefreshQueue(jobs)
            let workers = (0..<6).map { _ in
                Task { () -> Bool in
                    var reached = false
                    while let job = queue.next() {
                        do {
                            let result = try await FeedClient.refresh(job.url, etag: job.etag, lastModified: job.lastModified)
                            apply(.success(result), to: job.key)
                            reached = true
                        } catch {
                            apply(.failure(error), to: job.key)
                        }
                    }
                    return reached
                }
            }
            for worker in workers {
                let reached = await worker.value
                reachedAny = reachedAny || reached
            }
        }
        // Offline, so try again next time the app opens instead of waiting.
        if reachedAny { lastRefresh = .now }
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
            // Being offline isn't the feed's fault, so don't put a warning on every one.
            let own: [URLError.Code] = [.cancelled, .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed]
            if error is CancellationError || (error as? URLError).map({ own.contains($0.code) }) == true { return }
            feed.lastError = error.localizedDescription
        }
    }

    /// Adds new stories and updates changed ones without touching read or saved state.
    func merge(_ parsed: ParsedFeed, into feed: Feed, now: Date = .now) {
        let key = feed.url
        let isFirst = feed.lastRefreshed == nil
        let stored = (try? context.fetch(FetchDescriptor<Article>(predicate: #Predicate { $0.feedURL == key }))) ?? []
        var known = Dictionary(stored.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        if feed.siteURL == nil, let site = parsed.siteURL { feed.siteURL = site }

        // The identifier can change while the story stays the same.
        func story(_ link: String?, _ title: String) -> String? { link.map { $0 + "|" + title } }
        let byStory = Dictionary(stored.compactMap { a in story(a.link, a.title).map { ($0, a) } }, uniquingKeysWith: { a, _ in a })

        // Links that several stories here share, as in live blogs, don't tell them apart.
        let keys = parsed.items.map { Article.storyKey(link: $0.link) }
        let shared = Dictionary(keys.compactMap { $0 }.map { ($0, 1) }, uniquingKeysWith: +).filter { $0.value > 1 }
        // Stories already read or saved in another feed. Looked up once, if anything is new.
        lazy var elsewhere: [Article] = {
            let wanted = keys.compactMap { $0 }
            let filter = #Predicate<Article> { $0.feedURL != key && ($0.isRead || $0.isSaved) && wanted.contains($0.story) }
            return (try? context.fetch(FetchDescriptor<Article>.list(filter))) ?? []
        }()
        lazy var readElsewhere = Set(elsewhere.filter(\.isRead).map(\.story))
        lazy var savedElsewhere = Set(elsewhere.filter(\.isSaved).map(\.story))

        var current = Set<String>()
        for (item, itemKey) in zip(parsed.items, keys) {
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
                if let itemKey, shared[itemKey] == nil {
                    if readElsewhere.contains(itemKey) { article.isRead = true }
                    article.isSaved = savedElsewhere.contains(itemKey)
                }
                context.insert(article)
                known[uid] = article
            }
            if article.feed == nil { article.feed = feed }
            article.set(\.feedTitle, to: feed.title)
            article.set(\.title, to: item.title)
            article.set(\.author, to: item.author)
            article.set(\.link, to: item.link)
            article.set(\.story, to: itemKey.flatMap { shared[$0] == nil ? $0 : nil } ?? article.uid)
            article.set(\.image, to: item.image)
            article.set(\.imageWidth, to: item.imageWidth)
            if article.html != item.html || article.text.isEmpty {
                article.set(\.html, to: item.html)
                let text = HTMLText.plain(item.html)
                if text != article.text {
                    article.text = text
                    article.words = HTMLText.wordCount(text)
                    // Read the page again next time, but keep the story until then.
                    article.set(\.fullVersion, to: 0)
                    nothingMore.remove(article.uid)
                }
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
