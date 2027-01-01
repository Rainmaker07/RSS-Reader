import SwiftData
import UIKit
import WidgetKit

/// Hands the newest unread stories to the widget.
@MainActor
enum WidgetFeed {
    static func publish(_ library: Library) async {
        let since = Date.now.addingTimeInterval(-3 * 86_400)
        var recent = FetchDescriptor<Article>.list(#Predicate<Article> { !$0.isRead && !$0.isMuted && $0.published >= since })
        recent.fetchLimit = 80
        let articles = ((try? library.context.fetch(recent)) ?? []).oncePerStory
        // Different sources, with pictured stories first in line for the big spot.
        let varied = articles.capped(perFeed: 1).shown
        let ordered = varied.filter(\.hasLargeImage) + varied.filter { !$0.hasLargeImage }
        let picks = ordered.prefix(4).map { (uid: $0.uid, title: $0.title, feed: $0.feedTitle, url: $0.feedURL, image: $0.imageURL) }

        var stories: [WidgetContent.Story] = []
        for pick in picks {
            var picture: Data?
            if let url = pick.image, let image = await ImageStore.shared.image(for: url, pixels: 400) {
                picture = image.jpegData(compressionQuality: 0.6)
            }
            let icon = FeedIcons.shared.image(for: pick.url)?.pngData()
            stories.append(.init(id: pick.uid, title: pick.title, feedTitle: pick.feed, feedURL: pick.url, picture: picture, icon: icon))
        }
        let content = WidgetContent(stories: stories)
        guard content != SharedStore.read(WidgetContent.self, .widget) else { return }
        if SharedStore.write(content, .widget) { WidgetCenter.shared.reloadAllTimelines() }
    }
}

/// A few more seconds to finish in after leaving the app.
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.end() } }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
