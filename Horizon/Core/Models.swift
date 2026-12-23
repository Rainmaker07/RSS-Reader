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

    var storyKey: String { story.isEmpty ? Article.storyKey(link: link) ?? uid : story }

    /// The address without the tags publishers add to say which feed was clicked.
    static func storyKey(link: String?) -> String? {
        guard let link, var parts = URLComponents(string: link), parts.host != nil else { return nil }
        parts.scheme = "https"
        parts.host = parts.host?.lowercased()
        parts.fragment = nil
        let kept = parts.queryItems?.filter { item in
            let name = item.name.lowercased()
            return !(name.hasPrefix("utm_") || name.hasPrefix("at_") || ["source", "ref", "smid"].contains(name))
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
