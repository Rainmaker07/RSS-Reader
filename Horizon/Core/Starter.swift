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
