import Foundation
import SwiftData

/// What a refreshed feed changes, worked out without changing anything. Comparing and
/// reading the text is the slow part, so that happens in the background. Only the main
/// thread writes: a second writer would undo what the reader did in the meantime.
struct FeedPlan: Sendable {
    struct Story: Sendable {
        var uid: String
        /// Nil for stories already stored.
        var published: Date?
        var isOld = false
        var feedTitle = ""
        var title = ""
        var author: String?
        var link: String?
        var story = ""
        var image: String?
        var imageWidth = 0
        var html = ""
        /// Nil when the words are the same as before.
        var text: String?
        var words = 0
        var isMuted = false
    }

    var feedURL: String
    var siteURL: String?
    /// New and changed stories only.
    var stories: [Story] = []
    /// Old stories the publisher has dropped. Deleting them sooner would bring them back as unread.
    var expired: [String] = []

    static func make(_ parsed: ParsedFeed, for feed: Feed, in context: ModelContext, mute: Mute, now: Date = .now) -> FeedPlan {
        let key = feed.url
        let isFirst = feed.lastRefreshed == nil
        var plan = FeedPlan(feedURL: key, siteURL: parsed.siteURL)
        let stored = (try? context.fetch(FetchDescriptor<Article>(predicate: #Predicate { $0.feedURL == key }))) ?? []
        let known = Dictionary(stored.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })

        // The identifier can change while the story stays the same.
        func story(_ link: String?, _ title: String) -> String? { link.map { $0 + "|" + title } }
        let byStory = Dictionary(stored.compactMap { a in story(a.link, a.title).map { ($0, a) } }, uniquingKeysWith: { a, _ in a })

        // Links that several stories here share, as in live blogs, don't tell them apart.
        let keys = parsed.items.map { Article.storyKey(link: $0.link) }
        let shared = Dictionary(keys.compactMap { $0 }.map { ($0, 1) }, uniquingKeysWith: +).filter { $0.value > 1 }

        var current = Set<String>()
        for (position, item) in parsed.items.enumerated() {
            let uid = key + "|" + item.id
            guard current.insert(uid).inserted else { continue }
            let old = known[uid] ?? story(item.link, item.title).flatMap { byStory[$0] }
            if let old { current.insert(old.uid) }

            var new = Story(uid: old?.uid ?? uid, feedTitle: feed.title, title: item.title, author: item.author, link: item.link,
                            image: item.image, imageWidth: item.imageWidth, html: item.html)
            new.story = keys[position].flatMap { shared[$0] == nil ? $0 : nil } ?? new.uid
            if let old, old.html == item.html, !old.text.isEmpty {
                new.isMuted = mute.hides(title: item.title, text: old.text)
            } else {
                let text = HTMLText.plain(item.html)
                new.isMuted = mute.hides(title: item.title, text: text)
                if text != old?.text ?? "" {
                    new.text = text
                    new.words = HTMLText.wordCount(text)
                }
            }
            if let old {
                if new.differs(from: old) { plan.stories.append(new) }
            } else {
                // A new feed without dates would otherwise fill Today. Keeps the feed's order.
                let undated = isFirst ? now.addingTimeInterval(-3 * 86_400 - Double(position) * 60) : now
                let published = item.published.map { min($0, now) } ?? undated
                new.published = published
                // A new feed shouldn't arrive with years of unread stories.
                new.isOld = isFirst && (now.timeIntervalSince(published) > 14 * 86_400 || item.published == nil && position >= 10)
                plan.stories.append(new)
            }
        }
        plan.expired = stored.filter { article in
            !article.isKept && !current.contains(article.uid)
                && now.timeIntervalSince(article.published) > (article.isRead ? 60 : 90) * 86_400
        }.map(\.uid)
        return plan
    }
}

private extension FeedPlan.Story {
    func differs(from a: Article) -> Bool {
        text != nil || html != a.html || title != a.title || author != a.author || link != a.link || story != a.story
            || image != a.image || imageWidth != a.imageWidth || feedTitle != a.feedTitle || isMuted != a.isMuted || a.feed == nil
    }
}

extension Library {
    /// Stores what the plans say, and returns the new stories. All at once, so lists
    /// change one time instead of once for every feed.
    @discardableResult
    func apply(_ plans: [FeedPlan], now: Date = .now) -> [Article] {
        let stories = plans.flatMap(\.stories)
        let uids = stories.map(\.uid)
        let stored = uids.isEmpty ? [] : (try? context.fetch(FetchDescriptor<Article>(predicate: #Predicate { uids.contains($0.uid) }))) ?? []
        var known = Dictionary(stored.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let feeds = Dictionary(self.feeds.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })

        // Stories already read or saved in another feed.
        let wanted = stories.filter { $0.published != nil }.map(\.story)
        let elsewhere = wanted.isEmpty ? [] : (try? context.fetch(FetchDescriptor<Article>(
            predicate: #Predicate { ($0.isRead || $0.isSaved) && wanted.contains($0.story) }))) ?? []
        let readElsewhere = Set(elsewhere.filter(\.isRead).map(\.story))
        let savedElsewhere = Set(elsewhere.filter(\.isSaved).map(\.story))

        var added: [Article] = []
        for plan in plans {
            // The feed may have been removed while its request was in flight.
            guard let feed = feeds[plan.feedURL] else { continue }
            if feed.siteURL == nil, let site = plan.siteURL { feed.siteURL = site }
            for new in plan.stories {
                let article: Article
                if let existing = known[new.uid] {
                    article = existing
                } else {
                    // Without a date it was already stored, so it has been removed since.
                    guard let published = new.published else { continue }
                    article = Article(uid: new.uid, feedURL: plan.feedURL, published: published)
                    article.isRead = new.isOld || readElsewhere.contains(new.story)
                    if savedElsewhere.contains(new.story) {
                        article.isSaved = true
                        article.savedAt = now
                    }
                    context.insert(article)
                    known[new.uid] = article
                    added.append(article)
                }
                if article.feed == nil { article.feed = feed }
                article.set(\.feedTitle, to: feed.title)
                article.set(\.title, to: new.title)
                article.set(\.author, to: new.author)
                article.set(\.link, to: new.link)
                article.set(\.story, to: new.story)
                article.set(\.image, to: new.image)
                article.set(\.imageWidth, to: new.imageWidth)
                article.set(\.html, to: new.html)
                article.set(\.isMuted, to: new.isMuted)
                if let text = new.text, text != article.text {
                    article.text = text
                    article.words = new.words
                    // Read the page again next time, but keep the story until then.
                    article.set(\.fullVersion, to: 0)
                    nothingMore.remove(article.uid)
                }
            }
        }
        tidy(plans.flatMap(\.expired))
        return added
    }

    /// Adds new stories and updates changed ones without touching read or saved state.
    func merge(_ parsed: ParsedFeed, into feed: Feed, now: Date = .now) {
        apply([.make(parsed, for: feed, in: context, mute: Mute(Mute.saved), now: now)], now: now)
    }
}
