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

        let since = now.addingTimeInterval(-14 * 86_400)
        var recent = FetchDescriptor<Article>(predicate: #Predicate { $0.published >= since })
        recent.propertiesToFetch = [\.feedURL]
        var posts: [String: Int] = [:]
        for story in (try? context.fetch(recent)) ?? [] { posts[story.feedURL, default: 0] += 1 }
        let feeds = (try? context.fetch(FetchDescriptor<Feed>())) ?? []
        result.slowFeeds = Set(feeds.map(\.url).filter { posts[$0, default: 0] <= 10 })
        return result
    }
}
