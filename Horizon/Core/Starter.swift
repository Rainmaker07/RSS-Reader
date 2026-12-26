import Foundation

/// A few well-known feeds offered on first launch.
struct StarterFeed: Identifiable {
    var title: String
    var about: String
    var url: String
    var folder: String
    /// Set for sites with a single feed, which can then be found again if its address
    /// changes, and recognised when it was added by hand.
    var site: String?
    var id: String { url }

    static let all: [StarterFeed] = [
        .init(title: "BBC News", about: "World headlines", url: "https://feeds.bbci.co.uk/news/rss.xml", folder: "News"),
        .init(title: "The Verge", about: "Technology and culture", url: "https://www.theverge.com/rss/index.xml", folder: "Technology"),
        .init(title: "Ars Technica", about: "Technology in depth", url: "https://feeds.arstechnica.com/arstechnica/index", folder: "Technology"),
        .init(title: "Daring Fireball", about: "Apple and design", url: "https://daringfireball.net/feeds/main", folder: "Technology"),
        .init(title: "Quanta Magazine", about: "Science and maths", url: "https://www.quantamagazine.org/feed/", folder: "Science"),
        .init(title: "NASA", about: "Space news and pictures", url: "https://www.nasa.gov/feed/", folder: "Science"),
    ]

    var entry: OPML.Entry { .init(title: title, url: url, siteURL: nil, folder: folder) }
}

/// One-tap feeds in the Add sheet.
struct FeedGroup: Identifiable {
    var title: String
    var symbol: String
    var feeds: [StarterFeed]
    var note: String?
    var id: String { title }

    init(_ title: String, _ symbol: String, note: String? = nil, _ feeds: [StarterFeed]) {
        self.title = title
        self.symbol = symbol
        self.feeds = feeds
        self.note = note
    }

    static let all: [FeedGroup] = [
        FeedGroup("Fantasy and sci-fi books", "book.closed", [
            .init(title: "Reactor", about: "Reviews, essays and short fiction", url: "https://reactormag.com/feed/", folder: "Books", site: "reactormag.com"),
            .init(title: "Locus", about: "Book news, reviews and awards", url: "https://locusmag.com/feed/", folder: "Books", site: "locusmag.com"),
            .init(title: "Strange Horizons", about: "Short fiction and criticism", url: "https://strangehorizons.com/feed/", folder: "Books", site: "strangehorizons.com"),
        ]),
        FeedGroup("Science", "atom", [
            .init(title: "Nautilus", about: "Long, literary science essays", url: "https://nautil.us/feed/", folder: "Science", site: "nautil.us"),
            .init(title: "Knowable Magazine", about: "Clear, in-depth explainers", url: "https://knowablemagazine.org/rss", folder: "Science", site: "knowablemagazine.org"),
        ]),
        FeedGroup("Space", "moon.stars", [
            .init(title: "Space.com", about: "Space and astronomy news", url: "https://www.space.com/feeds/news", folder: "Space", site: "space.com"),
            .init(title: "Universe Today", about: "Daily astronomy news", url: "https://www.universetoday.com/feed", folder: "Space", site: "universetoday.com"),
            .init(title: "The Planetary Society", about: "Exploring other worlds", url: "https://www.planetary.org/rss/articles", folder: "Space", site: "planetary.org"),
            .init(title: "Centauri Dreams", about: "Interstellar travel and deep space", url: "https://www.centauri-dreams.org/feed/", folder: "Space", site: "centauri-dreams.org"),
        ]),
        FeedGroup("Good writing", "text.quote", [
            .init(title: "Aeon", about: "Essays on ideas and culture", url: "https://aeon.co/feed.rss", folder: "Essays", site: "aeon.co"),
            .init(title: "Longreads", about: "Hand-picked long stories", url: "https://longreads.com/feed/", folder: "Essays", site: "longreads.com"),
            .init(title: "The Marginalian", about: "Books, art and meaning", url: "https://www.themarginalian.org/feed/", folder: "Essays", site: "themarginalian.org"),
        ]),
        FeedGroup("History", "building.columns", [
            .init(title: "A Collection of Unmitigated Pedantry", about: "A historian on war, Rome and fantasy", url: "https://acoup.blog/feed/", folder: "History", site: "acoup.blog"),
            .init(title: "JSTOR Daily", about: "Stories from academic research", url: "https://daily.jstor.org/feed/", folder: "History", site: "daily.jstor.org"),
        ]),
        FeedGroup("Archaeology", "fossil.shell", [
            .init(title: "Archaeology Magazine", about: "News on finds and digs", url: "https://archaeology.org/feed/", folder: "Archaeology", site: "archaeology.org"),
            .init(title: "Sapiens", about: "Anthropology and archaeology", url: "https://www.sapiens.org/feed/", folder: "Archaeology", site: "sapiens.org"),
        ]),
        FeedGroup("The Athletic", "figure.baseball", [
            .init(title: "MLB", about: "", url: "https://www.nytimes.com/athletic/rss/mlb/", folder: "Sports"),
            .init(title: "Dodgers", about: "", url: "https://www.nytimes.com/athletic/rss/mlb/dodgers/", folder: "Sports"),
            .init(title: "Orlando Magic", about: "", url: "https://www.nytimes.com/athletic/rss/nba/magic/", folder: "Sports"),
        ]),
        FeedGroup("The Atlantic", "newspaper", note: "A story in more than one feed shows once. For full articles from The Athletic and The Atlantic, open one, tap the globe and sign in.", [
            .init(title: "The Atlantic", about: "Everything", url: "https://www.theatlantic.com/feed/all/", folder: "News"),
            .init(title: "Atlantic Politics", about: "", url: "https://www.theatlantic.com/feed/channel/politics/", folder: "News"),
            .init(title: "Atlantic Ideas", about: "", url: "https://www.theatlantic.com/feed/channel/ideas/", folder: "News"),
            .init(title: "Atlantic Technology", about: "", url: "https://www.theatlantic.com/feed/channel/technology/", folder: "News"),
        ]),
    ]
}

extension StarterFeed {
    /// Whether this address is the feed, however it was added.
    func matches(_ address: String) -> Bool {
        if address == url { return true }
        guard let site, let host = URL(string: address)?.host()?.lowercased() else { return false }
        return host == site || host.hasSuffix("." + site)
    }
}
