import Foundation

/// Decides what goes where on Today. Every story appears once, and a busy feed can't
/// push the others off the page.
struct TodayPage {
    struct Shelf: Identifiable {
        var folder: String
        var stories: [Article]
        /// How many more the folder holds than the row shows.
        var hidden = 0
        var id: String { folder }
    }

    struct More: Identifiable {
        var feedURL: String
        var feedTitle: String
        var count: Int
        var id: String { feedURL }
    }

    var lead: Article?
    var today: [Article] = []
    /// From feeds that post rarely, so they'd be gone before anyone saw them.
    var worthYourTime: [Article] = []
    var shelves: [Shelf] = []
    var yesterday: [Article] = []
    var more: [More] = []

    /// In the order they are shown, for moving from one to the next.
    private(set) var uids: [String] = []

    /// `stories` are newest first, and each one only once.
    init(stories: [Article], older: [Article] = [], day: Date, folders: [String: String], hasPictures: Bool, isWhole: Bool) {
        var rest = stories
        if hasPictures, let index = rest.firstIndex(where: \.hasLargeImage) { lead = rest.remove(at: index) }

        // Choosing one folder means wanting to see all of it.
        let shown = Set(stories.map(\.storyKey))
        if isWhole { worthYourTime = Array(older.filter { !shown.contains($0.storyKey) }.capped(perFeed: 2).shown.prefix(8)) }
        let names = Set(stories.map { folders[$0.feedURL] ?? "" })
        if isWhole, hasPictures, names.count > 1 {
            today = Array(rest.capped(perFeed: 2).shown.prefix(6))
            let used = Set(today.map(\.uid))
            let left = Dictionary(grouping: rest.filter { !used.contains($0.uid) }) { folders[$0.feedURL] ?? "" }
            // Stories without a folder come last.
            shelves = left.keys.sorted { a, b in
                a.isEmpty != b.isEmpty ? b.isEmpty : a.localizedStandardCompare(b) == .orderedAscending
            }.map { name in
                let mixed = (left[name] ?? []).capped(perFeed: 3)
                // One busy feed alone may fill its own shelf.
                let stories = mixed.shown.count < 6 ? left[name] ?? [] : mixed.shown
                let row = Array(stories.prefix(8))
                return Shelf(folder: name, stories: row, hidden: (left[name]?.count ?? 0) - row.count)
            }
        } else {
            let (shown, hidden) = isWhole && names.count > 1 ? rest.capped(perFeed: 8) : (rest, [:])
            today = shown.filter { $0.published >= day }
            yesterday = shown.filter { $0.published < day }
            let titles = Dictionary(rest.map { ($0.feedURL, $0.feedTitle) }, uniquingKeysWith: { a, _ in a })
            more = hidden.map { More(feedURL: $0.key, feedTitle: titles[$0.key] ?? "", count: $0.value) }
                .sorted { $0.feedTitle < $1.feedTitle }
        }
        uids = ([lead].compactMap { $0 } + today + worthYourTime + shelves.flatMap(\.stories) + yesterday).map(\.uid)
    }
}
