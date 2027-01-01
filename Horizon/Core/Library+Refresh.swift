import Foundation
import SwiftData

extension Library {
    func refreshIfStale() async {
        if let lastRefresh, Date.now.timeIntervalSince(lastRefresh) < 15 * 60 { return }
        await refreshAll()
    }

    /// Joins a refresh that is already running, so pulling down waits for it.
    func refreshAll() async {
        if let refreshing { return await refreshing.value }
        isRefreshing = true
        let task = Task {
            await refreshFeeds()
            refreshing = nil
            isRefreshing = false
        }
        refreshing = task
        await task.value
    }

    private func refreshFeeds() async {
        updateStoryKeys()
        save()
        let planner = await FeedPlanner.make(container)
        let mute = Mute(Mute.saved)
        let batch = RefreshBatch()
        news = []

        // Goes round again for feeds that were added while this was running.
        var tried = Set<String>()
        var reachedAny = false
        while true {
            let jobs: [RefreshQueue.Job] = feeds.filter { tried.insert($0.url).inserted }.compactMap { feed in
                URL(string: feed.url).map {
                    .init(url: $0, key: feed.url, etag: feed.etag, lastModified: feed.lastModified, isFirst: feed.lastRefreshed == nil)
                }
            }
            if jobs.isEmpty { break }
            // Plain tasks, not a task group: build 9 crashed inside Swift's TaskGroup
            // on iOS 27.2 while refreshing.
            let queue = RefreshQueue(jobs)
            let workers = (0..<6).map { _ in
                Task { () -> Bool in
                    var reached = false
                    while let job = queue.next() {
                        guard let reply = await Self.reply(for: job) else { continue }
                        var plan: FeedPlan?
                        if case .fresh(let parsed, _, _) = reply { plan = await planner.plan(parsed, for: job.key, mute: mute) }
                        if case .failed = reply {} else { reached = true }
                        batch.replies.append((job.key, reply, plan))
                        // Someone who just added feeds is waiting for them. Otherwise slow
                        // sites shouldn't hold up the rest for long.
                        if job.isFirst || announce != nil || ContinuousClock.now - batch.started > .seconds(6) { store(batch) }
                    }
                    return reached
                }
            }
            for worker in workers {
                let reached = await worker.value
                reachedAny = reachedAny || reached
            }
        }

        store(batch)
        // Offline, so try again next time the app opens instead of waiting.
        if reachedAny {
            lastRefresh = .now
            retryPictures()
        }
        contentChanged()
        keepSavedStoriesOffline()
        await WidgetFeed.publish(self)
    }

    private func store(_ batch: RefreshBatch) {
        let replies = batch.replies
        batch.replies = []
        batch.started = .now
        guard !replies.isEmpty else { return }
        store(replies)
    }

    func store(_ replies: [(key: String, reply: FeedReply, plan: FeedPlan?)]) {
        let added = Dictionary(grouping: apply(replies.compactMap(\.plan)).filter { !$0.isRead && !$0.isMuted }, by: \.feedURL)
        for (key, reply, _) in replies {
            guard let feed = feed(at: key) else { continue }
            if case .failed(let message) = reply {
                feed.lastError = message
                continue
            }
            if case .fresh(_, let etag, let lastModified) = reply {
                feed.etag = etag
                feed.lastModified = lastModified
            }
            if feed.notifies, feed.lastRefreshed != nil, let new = added[key], let first = new.max(by: { $0.published < $1.published }) {
                let item = News(feedTitle: feed.title, titles: new.map(\.title), firstUID: first.uid)
                news.append(item)
                announce?(item)
            }
            feed.lastError = nil
            feed.lastRefreshed = .now
        }
        save()
    }

    /// Stories stored by older builds have no key, or one made by older rules.
    private func updateStoryKeys() {
        let setting = "storyKeyVersion"
        guard UserDefaults.standard.integer(forKey: setting) < Article.storyKeyVersion,
              let all = try? context.fetch(FetchDescriptor<Article>()) else { return }
        for article in all { article.set(\.story, to: Article.storyKey(link: article.link) ?? article.uid) }
        UserDefaults.standard.set(Article.storyKeyVersion, forKey: setting)
    }

    /// Nil when the feed isn't to blame, so being offline doesn't put a warning on every one.
    private static func reply(for job: RefreshQueue.Job) async -> FeedReply? {
        do {
            switch try await FeedClient.refresh(job.url, etag: job.etag, lastModified: job.lastModified) {
            case .unchanged: return .unchanged
            case .fresh(let feed, let etag, let lastModified): return .fresh(feed, etag: etag, lastModified: lastModified)
            }
        } catch {
            let own: [URLError.Code] = [.cancelled, .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed]
            if error is CancellationError || (error as? URLError).map({ own.contains($0.code) }) == true { return nil }
            return .failed(error.localizedDescription)
        }
    }
}

/// Feeds still waiting to be fetched.
@MainActor
private final class RefreshQueue {
    struct Job: Sendable { var url: URL; var key: String; var etag: String?; var lastModified: String?; var isFirst: Bool }
    private var jobs: [Job]
    init(_ jobs: [Job]) { self.jobs = jobs }
    func next() -> Job? { jobs.popLast() }
}

enum FeedReply: Sendable {
    case unchanged
    case fresh(ParsedFeed, etag: String?, lastModified: String?)
    case failed(String)
}

/// Refreshed feeds waiting to be stored together.
@MainActor
private final class RefreshBatch {
    var replies: [(key: String, reply: FeedReply, plan: FeedPlan?)] = []
    var started = ContinuousClock.now
}
