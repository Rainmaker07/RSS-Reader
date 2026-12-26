import Foundation
import SwiftData

/// Numbers shown next to feeds. Worked out in the background, because counting means
/// looking at every unread story.
struct LibraryCounts: Sendable, Equatable {
    var unread = 0
    var longReads = 0
    var perFeed: [String: Int] = [:]
    /// Feeds that post so rarely that busy ones would bury them.
    var slowFeeds: Set<String> = []

    static func make(in container: ModelContainer, now: Date = .now) -> LibraryCounts {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var result = LibraryCounts()

        var unread = FetchDescriptor<Article>(predicate: #Predicate { !$0.isRead && !$0.isMuted })
        unread.propertiesToFetch = [\.uid, \.feedURL, \.story, \.words, \.fullWords]
        let stories = (try? context.fetch(unread)) ?? []
        for story in stories { result.perFeed[story.feedURL, default: 0] += 1 }
        let once = stories.oncePerStory
        result.unread = once.count
        result.longReads = once.count { max($0.words, $0.fullWords) >= Article.longReadWords }

        // Posts a day, over the time the stored stories cover. A new feed only holds its
        // latest few, so counting them alone would make a busy one look slow.
        let since = now.addingTimeInterval(-60 * 86_400)
        var recent = FetchDescriptor<Article>(predicate: #Predicate { $0.published >= since })
        recent.propertiesToFetch = [\.feedURL, \.published]
        var posts: [String: (count: Int, oldest: Date)] = [:]
        for story in (try? context.fetch(recent)) ?? [] {
            let known = posts[story.feedURL] ?? (0, now)
            posts[story.feedURL] = (known.count + 1, min(known.oldest, story.published))
        }
        result.slowFeeds = Set(posts.filter { _, posts in
            Double(posts.count) / max(3, now.timeIntervalSince(posts.oldest) / 86_400) <= 0.8
        }.keys)
        return result
    }
}
