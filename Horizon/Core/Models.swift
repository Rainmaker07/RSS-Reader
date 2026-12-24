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
    var feedURL: String = ""
    var feedTitle: String = ""
    var feed: Feed?

    init(uid: String, feedURL: String, published: Date) {
        self.uid = uid
        self.feedURL = feedURL
        self.published = published
    }

    var storyKey: String { story.isEmpty ? uid : story }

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
    var minutes: Int { max(1, Int((Double(max(words, fullWords)) / 230).rounded())) }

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

extension FetchDescriptor where T == Article {
    /// Newest first, with only what a list shows. The text of each story, by far the
    /// largest part, is read when it is needed.
    static func list(_ filter: Predicate<Article>? = nil) -> Self {
        var descriptor = Self(predicate: filter, sortBy: [SortDescriptor(\.published, order: .reverse)])
        descriptor.propertiesToFetch = [\.uid, \.title, \.link, \.image, \.imageWidth, \.published, \.words, \.fullWords,
                                        \.story, \.isRead, \.isSaved, \.feedURL, \.feedTitle]
        return descriptor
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
}
