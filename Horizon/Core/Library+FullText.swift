import Foundation
import Network
import SwiftData

/// How looking for a whole story ended.
enum FullStory: Sendable { case ready, nothingMore, failed }

extension Library {
    /// `again` reloads the page, for after signing in.
    @discardableResult
    func loadFullText(for article: Article, again: Bool = false) async -> FullStory {
        let uid = article.uid
        guard let link = article.linkURL,
              FullText.shouldFetch(link: link, feedWords: article.words, siteURL: article.feed?.siteURL ?? article.feedURL)
        else {
            article.dropFullStory()
            return .nothingMore
        }
        // Signing in can open up more than this one story.
        if again { lookAgain() }
        if !again {
            if article.fullVersion == FullText.version { return article.fullHTML != nil ? .ready : .nothingMore }
            if nothingMore.contains(uid) { return .nothingMore }
            // It may already be on its way, because it was next in line.
            if let running = loading[uid] { return await running.value }
        }
        let task = Task { () -> FullStory in
            let full = await PageLoader.article(at: link, feed: article.html, title: article.title)
            // The story may have been removed while its page loaded.
            guard !article.isGone, let full else { return .failed }
            return apply(full, to: article) ? .ready : .nothingMore
        }
        loading[uid] = task
        let result = await task.value
        if loading[uid] == task { loading[uid] = nil }
        return result
    }

    /// Whether the page had more than the feed.
    @discardableResult
    func apply(_ full: FullArticle, to article: Article) -> Bool {
        let isOutdated = article.fullVersion != FullText.version
        let teaser = article.title + " " + article.text.prefix(400)
        let isAbout = FullText.isAbout(teaser, page: full.page ?? HTMLText.plain(full.html))
        guard FullText.isFuller(words: full.words, than: article.words), isOutdated || full.words > article.fullWords, isAbout else {
            nothingMore.insert(article.uid)
            // An older, messier copy is worse than what the feed sent.
            if isOutdated { article.dropFullStory() }
            // Remembered for good, unless it wasn't the story's page, such as a robot check.
            if isAbout {
                article.set(\.fullVersion, to: FullText.version)
                save()
            }
            return article.fullHTML != nil
        }
        article.fullHTML = full.html
        article.fullWords = full.words
        article.fullImage = full.image
        article.fullVersion = FullText.version
        save()
        return true
    }

    /// Whether there is no point looking at the page.
    func isSettled(_ article: Article) -> Bool {
        article.fullVersion == FullText.version || nothingMore.contains(article.uid)
    }

    /// Signing in can open up pages that had nothing more before.
    func lookAgain() {
        nothingMore.removeAll()
        let version = FullText.version
        let filter = #Predicate<Article> { $0.fullVersion == version && $0.fullHTML == nil }
        for article in (try? context.fetch(FetchDescriptor<Article>(predicate: filter))) ?? [] { article.fullVersion = 0 }
        save()
    }

    /// One hidden page at a time. The story on screen doesn't wait in this line.
    private func inTurn(_ work: @escaping @MainActor () async -> Void) async {
        let previous = quietQueue
        let task = Task {
            await previous?.value
            await work()
        }
        quietQueue = task
        await task.value
    }

    /// Fetches stories the reader is likely to open, one after another. Finding out how
    /// long they are also fills in Long reads.
    func preload(_ articles: [Article]) async {
        guard UserDefaults.standard.object(forKey: FullText.settingKey) as? Bool ?? true, Connection.shared.isUnmetered else { return }
        for article in articles {
            guard !Task.isCancelled else { return }
            guard !article.isGone, !isSettled(article) else { continue }
            await inTurn { if !article.isGone { await self.loadFullText(for: article) } }
        }
        if !articles.isEmpty { updateCounts() }
    }

    // MARK: Saved stories

    /// Fetches the whole story and its pictures, so it can be read without a connection.
    func keepOffline(_ article: Article) {
        keptOffline.insert(article.uid)
        Task { await keepForReading(article) }
    }

    /// Stories saved by an older build, or while offline.
    func keepSavedStoriesOffline() {
        guard Connection.shared.isUnmetered else { return }
        let saved = FetchDescriptor<Article>.list(#Predicate<Article> { $0.isSaved })
        let waiting = ((try? context.fetch(saved)) ?? []).filter { !keptOffline.contains($0.uid) }
        guard !waiting.isEmpty else { return }
        keptOffline.formUnion(waiting.map(\.uid))
        Task {
            for article in waiting { await keepForReading(article) }
        }
    }

    private func keepForReading(_ article: Article) async {
        await inTurn {
            guard !article.isGone, article.isSaved else { return }
            await self.loadFullText(for: article)
            guard !article.isGone, article.isSaved else { return }
            await SavedPictures.keep(ReaderPage.pictures(in: article))
        }
    }

    func forgetOffline(_ article: Article) {
        keptOffline.remove(article.uid)
        SavedPictures.remove(ReaderPage.pictures(in: article))
    }
}

/// Knows whether it is fine to fetch things nobody asked for yet.
final class Connection: Sendable {
    static let shared = Connection()
    private let monitor = NWPathMonitor()

    private init() { monitor.start(queue: DispatchQueue(label: "Connection")) }

    var isUnmetered: Bool {
        let path = monitor.currentPath
        return path.status == .satisfied && !path.isExpensive && !path.isConstrained
    }
}
