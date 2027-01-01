import SwiftData
import SwiftUI

@main
struct HorizonApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate: AppDelegate
    @State private var library = Self.open()

    private static func open() -> Library? {
        (try? ModelContainer(for: Feed.self, Article.self, Highlight.self)).map { Library(container: $0) }
    }

    var body: some Scene {
        let library = library
        WindowGroup {
            if let library {
                RootView().environment(library).modelContainer(library.container)
            } else {
                ContentUnavailableView {
                    Label("Horizon can’t open your stories", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Your iPhone may be out of space. Free some up, then try again.")
                } actions: {
                    Button("Try again") { self.library = Self.open() }.buttonStyle(.glass)
                }
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            if let library { await BackgroundRefresh.run(library) }
        }
    }
}

struct RootView: View {
    enum Section: Hashable { case today, feeds, saved, search }

    @Environment(Library.self) private var library
    @Environment(\.scenePhase) private var phase
    @State private var section = Section.today
    @State private var todayPath = NavigationPath()
    /// Moves Today on when the date rolls over, without closing an open story.
    @State private var day = Calendar.current.startOfDay(for: .now)

    var body: some View {
        TabView(selection: $section) {
            Tab("Today", systemImage: "doc.text.image", value: Section.today) {
                TodayView(day: day, slowFeeds: library.counts.slowFeeds, path: $todayPath, showFeeds: { section = .feeds })
            }
            Tab("Feeds", systemImage: "dot.radiowaves.up.forward", value: Section.feeds) { FeedsView() }
            Tab("Saved", systemImage: "bookmark", value: Section.saved) { SavedView() }
            Tab(value: Section.search, role: .search) { SearchView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tint(.primary)
        .overlay(alignment: .bottom) { NoticeView() }
        .task(id: phase) {
            switch phase {
            case .active:
                day = Calendar.current.startOfDay(for: .now)
                library.contentChanged()
                if library.importSharedFeeds() { await library.refreshAll() } else { await library.refreshIfStale() }
            case .background:
                BackgroundRefresh.schedule()
                library.save()
                // Without this iOS may suspend the app before the widget has its pictures.
                let time = BackgroundTime()
                await WidgetFeed.publish(library)
                time.end()
            default:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            day = Calendar.current.startOfDay(for: .now)
        }
        .onOpenURL { url in
            if let uid = StoryAddress.uid(in: url) { Router.shared.story = uid }
        }
        .onChange(of: Router.shared.story, initial: true) { _, uid in
            guard let uid else { return }
            Router.shared.story = nil
            guard library.article(uid) != nil else { return }
            Router.shared.opened += 1
            section = .today
            todayPath = NavigationPath([route(to: uid)])
        }
        #if DEBUG
        .task { await Demo.prepare(library) { section = $0 } }
        #endif
    }

    /// The story among the recent ones, so there's somewhere to go next.
    private func route(to uid: String) -> ReaderRoute {
        let since = day.addingTimeInterval(-2 * 86_400)
        var recent = FetchDescriptor<Article>.list(#Predicate<Article> { $0.published >= since && !$0.isMuted })
        recent.fetchLimit = 200
        var uids = ((try? library.context.fetch(recent)) ?? []).oncePerStory.map(\.uid)
        if !uids.contains(uid) { uids.insert(uid, at: 0) }
        return ReaderRoute(uids: uids, index: uids.firstIndex(of: uid) ?? 0)
    }
}

/// The message at the bottom of the screen, with a way to undo.
private struct NoticeView: View {
    @Environment(Library.self) private var library

    var body: some View {
        ZStack {
            if let notice = library.notice {
                HStack(spacing: 14) {
                    Text(notice.text).font(.subheadline)
                    if let undo = notice.undo {
                        Button("Undo") {
                            undo()
                            library.notice = nil
                        }
                        .font(.subheadline.bold())
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassEffect(.regular.interactive())
                .padding(.bottom, 72)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: notice.id) {
                    AccessibilityNotification.Announcement(notice.text).post()
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { library.notice = nil }
                }
            }
        }
        .animation(.snappy, value: library.notice?.id)
    }
}

#if DEBUG
/// Launch arguments that CI uses to take screenshots, e.g. `-starter YES -screen feeds`.
@MainActor
enum Demo {
    static var openFirst: Bool { UserDefaults.standard.bool(forKey: "openFirst") }
    static var showAdd: Bool { UserDefaults.standard.bool(forKey: "showAdd") }
    static var showText: Bool { UserDefaults.standard.bool(forKey: "showText") }
    /// Skips to a later part of Today.
    static var scrolls: Bool { UserDefaults.standard.bool(forKey: "scrolls") }

    static func prepare(_ library: Library, go: (RootView.Section) -> Void) async {
        switch UserDefaults.standard.string(forKey: "screen") {
        case "feeds": go(.feeds)
        case "saved": go(.saved)
        case "search": go(.search)
        default: break
        }
        if UserDefaults.standard.bool(forKey: "starter"), library.feeds.isEmpty {
            _ = library.importFeeds(StarterFeed.all.map(\.entry))
            await library.refreshAll()
        }
    }
}
#endif
