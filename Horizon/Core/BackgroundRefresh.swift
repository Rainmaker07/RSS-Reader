import BackgroundTasks
import UIKit
import UserNotifications

/// Looks for new stories now and then while Horizon is closed. iOS decides exactly when.
@MainActor
enum BackgroundRefresh {
    nonisolated static let identifier = "com.rainmaker07.horizon.refresh"

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = .now.addingTimeInterval(60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func run(_ library: Library) async {
        schedule()
        await library.refreshAll()
        for item in library.news { await notify(item) }
        library.news = []
    }

    private static func notify(_ news: FeedWriter.News) async {
        let content = UNMutableNotificationContent()
        content.title = news.feedTitle
        content.body = news.titles.count == 1 ? news.titles[0]
            : "\(news.titles.count) new stories: " + news.titles.prefix(3).joined(separator: " · ")
        content.sound = .default
        content.threadIdentifier = news.feedTitle
        content.userInfo = ["uid": news.firstUID]
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: news.firstUID, content: content, trigger: nil))
    }

    /// Asks the first time. False when notifications are turned off for Horizon.
    static func askToNotify() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }
}

/// A story to open, from the widget or a notification.
@MainActor
@Observable
final class Router {
    static let shared = Router()
    var story: String?
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let uid = response.notification.request.content.userInfo["uid"] as? String
        await MainActor.run { Router.shared.story = uid }
    }
}
