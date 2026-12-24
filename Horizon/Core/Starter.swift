import Foundation

/// A few well-known feeds offered on first launch.
struct StarterFeed: Identifiable {
    var title: String
    var about: String
    var url: String
    var folder: String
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
extension StarterFeed {
    static let science: [StarterFeed] = [
        .init(title: "Space.com", about: "Space and astronomy", url: "https://www.space.com/feeds/news", folder: "Science"),
    ]

    static let athletic: [StarterFeed] = [
        .init(title: "MLB", about: "The Athletic", url: "https://www.nytimes.com/athletic/rss/mlb/", folder: "Sports"),
        .init(title: "Dodgers", about: "The Athletic", url: "https://www.nytimes.com/athletic/rss/mlb/dodgers/", folder: "Sports"),
        .init(title: "Orlando Magic", about: "The Athletic", url: "https://www.nytimes.com/athletic/rss/nba/magic/", folder: "Sports"),
    ]

    static let atlantic: [StarterFeed] = [
        .init(title: "The Atlantic", about: "Everything", url: "https://www.theatlantic.com/feed/all/", folder: "News"),
        .init(title: "Atlantic Politics", about: "The Atlantic", url: "https://www.theatlantic.com/feed/channel/politics/", folder: "News"),
        .init(title: "Atlantic Ideas", about: "The Atlantic", url: "https://www.theatlantic.com/feed/channel/ideas/", folder: "News"),
        .init(title: "Atlantic Technology", about: "The Atlantic", url: "https://www.theatlantic.com/feed/channel/technology/", folder: "News"),
    ]
}
