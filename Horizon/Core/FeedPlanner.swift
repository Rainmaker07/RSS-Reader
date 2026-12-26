import Foundation
import SwiftData

/// Compares feeds with what is stored, away from the main thread so scrolling stays
/// smooth. It never changes anything itself; see `FeedPlan`.
@ModelActor
actor FeedPlanner {
    /// Made away from the main thread, or its work would run there.
    static func make(_ container: ModelContainer) async -> FeedPlanner {
        await Task.detached { FeedPlanner(modelContainer: container) }.value
    }

    func plan(_ parsed: ParsedFeed, for key: String, mute: Mute) -> FeedPlan? {
        guard let feed = try? modelContext.fetch(FetchDescriptor<Feed>(predicate: #Predicate { $0.url == key })).first else { return nil }
        return FeedPlan.make(parsed, for: feed, in: modelContext, mute: mute)
    }

    /// Stories to hide and stories to show again, now that the muted words have changed.
    func changes(for mute: Mute) -> (hide: [String], show: [String]) {
        var hide: [String] = [], show: [String] = []
        for article in (try? modelContext.fetch(FetchDescriptor<Article>())) ?? [] {
            let isMuted = mute.hides(title: article.title, text: article.text)
            guard isMuted != article.isMuted else { continue }
            if isMuted { hide.append(article.uid) } else { show.append(article.uid) }
        }
        return (hide, show)
    }
}
