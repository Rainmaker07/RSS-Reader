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
        // Told as they arrive: iOS may stop the app before every feed has answered.
        var sending: [Task<Void, Never>] = []
        library.announce = { item in sending.append(Task { await notify(item) }) }
        // Any that a refresh already under way has found.
        if library.isRefreshing { library.news.forEach { library.announce?($0) } }
        await library.refreshAll()
        library.announce = nil
        library.news = []
        for task in sending { await task.value }
    }

    private static func notify(_ news: Library.News) async {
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
    /// Goes up when a story is opened this way, so open sheets make room for it.
    var opened = 0
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    // On the main thread: answering from another one can crash.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        Router.shared.story = response.notification.request.content.userInfo["uid"] as? String
    }
}
