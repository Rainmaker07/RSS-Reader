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
        save()
        let writer = await FeedWriter.make(context.container)
        await writer.prepare(muted: Mute.saved)

        // Goes round again for feeds that were added while this was running.
        var tried = Set<String>()
        var reachedAny = false
        while true {
            let jobs: [RefreshQueue.Job] = feeds.filter { tried.insert($0.url).inserted }.compactMap { feed in
                URL(string: feed.url).map { .init(url: $0, key: feed.url, etag: feed.etag, lastModified: feed.lastModified) }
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
                        if case .failed = reply {} else { reached = true }
                        await writer.store(reply, for: job.key)
                    }
                    return reached
                }
            }
            for worker in workers {
                let reached = await worker.value
                reachedAny = reachedAny || reached
            }
        }

        let summary = await writer.finish()
        nothingMore.subtract(summary.changed)
        news = summary.isSaved ? summary.news : []
        tidy(summary.expired)
        save()
        // Offline, so try again next time the app opens instead of waiting.
        if reachedAny, summary.isSaved { lastRefresh = .now }
        contentChanged()
        keepSavedStoriesOffline()
        await WidgetFeed.publish(self)
    }

    /// Nil when the feed isn't to blame, so being offline doesn't put a warning on every one.
    private static func reply(for job: RefreshQueue.Job) async -> FeedWriter.Reply? {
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
    struct Job: Sendable { var url: URL; var key: String; var etag: String?; var lastModified: String? }
    private var jobs: [Job]
    init(_ jobs: [Job]) { self.jobs = jobs }
    func next() -> Job? { jobs.popLast() }
}
