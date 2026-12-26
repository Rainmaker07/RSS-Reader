import Foundation
import SwiftData

/// Adds a feed's new stories and updates changed ones, without touching what the
/// reader did with them. Works in whichever context it is given.
struct FeedMerge {
    var context: ModelContext
    var mute = Mute([])
    var now = Date.now

    struct Outcome {
        var new: [Article] = []
        /// Stories whose text changed.
        var changed: Set<String> = []
        /// Old stories the publisher has dropped. Deleting them sooner would bring them back as unread.
        var expired: [String] = []
    }

    @discardableResult
    func merge(_ parsed: ParsedFeed, into feed: Feed) -> Outcome {
        var outcome = Outcome()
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
        for (position, (item, itemKey)) in zip(parsed.items, keys).enumerated() {
            let uid = key + "|" + item.id
            guard current.insert(uid).inserted else { continue }
            let article: Article
            if let existing = known[uid] {
                article = existing
            } else if let same = story(item.link, item.title).flatMap({ byStory[$0] }) {
                current.insert(same.uid)
                article = same
            } else {
                article = Article(uid: uid, feedURL: key, published: date(of: item, at: position, isFirst: isFirst))
                // A new feed shouldn't arrive with years of unread stories.
                article.isRead = isFirst && (now.timeIntervalSince(article.published) > 14 * 86_400
                    || item.published == nil && position >= 10)
                if let itemKey, shared[itemKey] == nil {
                    if readElsewhere.contains(itemKey) { article.isRead = true }
                    if savedElsewhere.contains(itemKey) {
                        article.isSaved = true
                        article.savedAt = now
                    }
                }
                context.insert(article)
                known[uid] = article
                outcome.new.append(article)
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
                    outcome.changed.insert(article.uid)
                }
            }
            article.set(\.isMuted, to: mute.hides(title: article.title, text: article.text))
        }
        outcome.expired = stored.filter { article in
            !article.isKept && !current.contains(article.uid)
                && now.timeIntervalSince(article.published) > (article.isRead ? 60 : 90) * 86_400
        }.map(\.uid)
        return outcome
    }

    private func date(of item: ParsedItem, at position: Int, isFirst: Bool) -> Date {
        if let published = item.published { return min(published, now) }
        // A new feed without dates would otherwise fill Today. Keeps the feed's order.
        return isFirst ? now.addingTimeInterval(-3 * 86_400 - Double(position) * 60) : now
    }
}
