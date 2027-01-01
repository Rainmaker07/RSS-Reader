import Foundation
import SwiftData

// Every property has a default and nothing is marked unique, so these models
// can move to iCloud sync later without a schema change.

@Model
final class Feed {
    var url: String = ""
    var title: String = ""
    var siteURL: String?
    /// Empty when the feed isn't in a folder.
    var folder: String = ""
    var added: Date = Date.now
    var lastRefreshed: Date?
    var lastError: String?
    var etag: String?
    var lastModified: String?
    /// Whether new stories found in the background send a notification.
    var notifies: Bool = false
    @Relationship(deleteRule: .cascade, inverse: \Article.feed) var articles: [Article]? = []

    init(url: String, title: String, siteURL: String? = nil, folder: String = "") {
        self.url = url
        self.title = title
        self.siteURL = siteURL
        self.folder = folder
    }
}

@Model
final class Article {
    /// Feed address plus the publisher's identifier.
    var uid: String = ""
    var title: String = ""
    var author: String?
    var link: String?
    var html: String = ""
    var text: String = ""
    var image: String?
    /// Width the publisher declared, or 0 when unknown.
    var imageWidth: Int = 0
    var published: Date = Date.now
    var words: Int = 0
    /// The whole story, read from the publisher's page.
    var fullHTML: String?
    var fullWords: Int = 0
    var fullImage: String?
    /// Below `FullText.version` when the full story should be read again.
    var fullVersion: Int = 0
    /// The same for every copy of a story that two feeds both carry.
    var story: String = ""
    var isRead: Bool = false
    var isSaved: Bool = false
    var savedAt: Date?
    /// Holds a word the reader never wants to see.
    var isMuted: Bool = false
    /// Highlighted stories are kept, like saved ones.
    var hasHighlights: Bool = false
    /// The paragraph last at the top of the screen, to carry on from there.
    var place: Int = 0
    var feedURL: String = ""
    var feedTitle: String = ""
    var feed: Feed?

    init(uid: String, feedURL: String, published: Date) {
        self.uid = uid
        self.feedURL = feedURL
        self.published = published
    }

    var storyKey: String { story.isEmpty ? uid : story }
    /// Removed while something was still working on it.
    var isGone: Bool { modelContext == nil || isDeleted }

    /// Raise this when `storyKey(link:)` changes, so stored stories are keyed again.
    static let storyKeyVersion = 2
    private static let trackingTags: Set = ["source", "ref", "smid", "cmp", "fbclid", "gclid", "partner"]

    /// The address without the tags publishers add to say which feed was clicked.
    /// Nil for a home page, which some feeds give as the link of every story.
    static func storyKey(link: String?) -> String? {
        guard let link, var parts = URLComponents(string: link), parts.host != nil else { return nil }
        if ["", "/"].contains(parts.path), parts.query == nil, parts.fragment == nil { return nil }
        parts.scheme = "https"
        parts.host = parts.host?.lowercased()
        let kept = parts.queryItems?.filter { item in
            let name = item.name.lowercased()
            return !(name.hasPrefix("utm_") || name.hasPrefix("at_") || trackingTags.contains(name))
        }
        parts.queryItems = kept?.isEmpty == false ? kept : nil
        return parts.string
    }

    var linkURL: URL? { link.flatMap { URL(string: $0) } }
    var imageURL: URL? { image.flatMap { URL(string: $0) } }
    /// Small thumbnails look blurry as a lead picture.
    var hasLargeImage: Bool { image != nil && (imageWidth == 0 || imageWidth >= 600) }
    /// Some feeds only send a thumbnail, so prefer the page's own lead picture then.
    func leadImage(full: Bool) -> String? {
        full && image != nil && !hasLargeImage ? fullImage ?? image : image
    }
    var isKept: Bool { isSaved || hasHighlights }
    /// Nil while only a short teaser is known, whose length says nothing about the story's.
    var minutes: Int? {
        guard fullWords > 0 || words >= 300 else { return nil }
        return max(1, Int((Double(max(words, fullWords)) / 230).rounded()))
    }

    static let longReadWords = 1200

    /// Writes only real changes. Setting a stored property to the value it already has
    /// would still save the story again and redraw every list showing it.
    func set<Value: Equatable>(_ property: ReferenceWritableKeyPath<Article, Value>, to value: Value) {
        if self[keyPath: property] != value { self[keyPath: property] = value }
    }

    func dropFullStory() {
        set(\.fullHTML, to: nil)
        set(\.fullWords, to: 0)
        set(\.fullImage, to: nil)
    }
}

/// A passage marked in a story. Holds what it needs to be read without it.
@Model
final class Highlight {
    var key: String = UUID().uuidString
    var articleUID: String = ""
    var articleTitle: String = ""
    var feedTitle: String = ""
    var quote: String = ""
    /// Which one to mark when the same words appear more than once.
    var occurrence: Int = 0
    var note: String = ""
    var created: Date = Date.now

    init(article: Article, quote: String, occurrence: Int) {
        articleUID = article.uid
        articleTitle = article.title
        feedTitle = article.feedTitle
        self.quote = quote
        self.occurrence = occurrence
    }
}

extension FetchDescriptor where T == Article {
    /// Newest first. Asking for only some properties (`propertiesToFetch`) made
    /// launches slower, not faster, when timed on iOS 26.
    static func list(_ filter: Predicate<Article>? = nil) -> Self {
        Self(predicate: filter, sortBy: [SortDescriptor(\.published, order: .reverse)])
    }
}

extension Array where Element == Feed {
    var folderNames: [String] {
        Set(map(\.folder)).subtracting([""]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func addresses(inFolder name: String) -> Set<String> { Set(filter { $0.folder == name }.map(\.url)) }
}

extension Array where Element == Article {
    /// Each story once, however many feeds carry it, keeping the list's order. The
    /// copy from the most specific feed wins, so a team's feed beats its league's.
    var oncePerStory: [Article] {
        var best: [String: Article] = [:]
        for article in self {
            let key = article.storyKey
            if let other = best[key], (other.feedURL.count, other.feedURL) >= (article.feedURL.count, article.feedURL) { continue }
            best[key] = article
        }
        return filter { best[$0.storyKey] === $0 }
    }

    /// At most this many stories from each feed, and how many were left out.
    func capped(perFeed limit: Int) -> (shown: [Article], hidden: [String: Int]) {
        var taken: [String: Int] = [:]
        var hidden: [String: Int] = [:]
        let shown = filter { article in
            taken[article.feedURL, default: 0] += 1
            guard taken[article.feedURL, default: 0] > limit else { return true }
            hidden[article.feedURL, default: 0] += 1
            return false
        }
        return (shown, hidden)
    }
}
