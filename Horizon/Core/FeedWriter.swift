import Foundation
import SwiftData

/// Stores refreshed feeds away from the main thread, so scrolling stays smooth, and in
/// a few large steps, so lists don't move about while feeds come in one by one.
@ModelActor
actor FeedWriter {
    enum Reply: Sendable {
        case unchanged
        case fresh(ParsedFeed, etag: String?, lastModified: String?)
        case failed(String)
    }

    /// New stories of a feed the reader wants to hear about.
    struct News: Sendable, Equatable {
        var feedTitle: String
        var titles: [String]
        var firstUID: String
    }

    struct Summary: Sendable {
        var changed: Set<String> = []
        var expired: [String] = []
        var news: [News] = []
        var isSaved = true
    }

    private var summary = Summary()
    private var lastSave = ContinuousClock.now
    private var mute = Mute([])

    /// Made away from the main thread, or its work would run there.
    static func make(_ container: ModelContainer) async -> FeedWriter {
        await Task.detached { FeedWriter(modelContainer: container) }.value
    }

    func prepare(muted: [String]) {
        modelContext.autosaveEnabled = false
        mute = Mute(muted)
        updateStoryKeys()
    }

    func store(_ reply: Reply, for key: String) {
        // The feed may have been removed while its request was in flight.
        guard let feed = try? modelContext.fetch(FetchDescriptor<Feed>(predicate: #Predicate { $0.url == key })).first else { return }
        let isFirst = feed.lastRefreshed == nil
        switch reply {
        case .unchanged:
            feed.lastError = nil
            feed.lastRefreshed = .now
        case .fresh(let parsed, let etag, let lastModified):
            let outcome = FeedMerge(context: modelContext, mute: mute).merge(parsed, into: feed)
            summary.changed.formUnion(outcome.changed)
            summary.expired += outcome.expired
            let news = outcome.new.filter { !$0.isRead && !$0.isMuted }
            if feed.notifies, !isFirst, let first = news.max(by: { $0.published < $1.published }) {
                summary.news.append(News(feedTitle: feed.title, titles: news.map(\.title), firstUID: first.uid))
            }
            feed.etag = etag
            feed.lastModified = lastModified
            feed.lastError = nil
            feed.lastRefreshed = .now
        case .failed(let message):
            feed.lastError = message
        }
        // Someone who just added feeds is waiting for them. Otherwise slow sites shouldn't hold up the rest.
        if isFirst || ContinuousClock.now - lastSave > .seconds(6) { save() }
    }

    func finish() -> Summary {
        save()
        return summary
    }

    func applyMute(_ words: [String]) {
        let mute = Mute(words)
        for article in (try? modelContext.fetch(FetchDescriptor<Article>())) ?? [] {
            article.set(\.isMuted, to: mute.hides(title: article.title, text: article.text))
        }
        save()
    }

    private func save() {
        lastSave = .now
        guard modelContext.hasChanges else { return }
        do {
            try modelContext.save()
        } catch {
            // Nothing is lost: the next refresh fetches the same stories again.
            modelContext.rollback()
            summary.isSaved = false
        }
    }

    /// Stories stored by older builds have no key, or one made by older rules.
    private func updateStoryKeys() {
        let setting = "storyKeyVersion"
        guard UserDefaults.standard.integer(forKey: setting) < Article.storyKeyVersion,
              let all = try? modelContext.fetch(FetchDescriptor<Article>()) else { return }
        for article in all { article.set(\.story, to: Article.storyKey(link: article.link) ?? article.uid) }
        save()
        UserDefaults.standard.set(Article.storyKeyVersion, forKey: setting)
    }
}
