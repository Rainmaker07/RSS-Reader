import SwiftData
import SwiftUI

@main
struct HorizonApp: App {
    private let container: ModelContainer
    @State private var library: Library

    init() {
        do {
            container = try ModelContainer(for: Feed.self, Article.self)
        } catch {
            fatalError("Couldn’t open the library: \(error)")
        }
        _library = State(initialValue: Library(context: container.mainContext))
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(library)
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    enum Section: Hashable { case today, feeds, saved, search }

    @Environment(Library.self) private var library
    @Environment(\.scenePhase) private var phase
    @State private var section = Section.today
    /// Moves Today on when the date rolls over, without closing an open story.
    @State private var day = Calendar.current.startOfDay(for: .now)

    var body: some View {
        TabView(selection: $section) {
            Tab("Today", systemImage: "doc.text.image", value: Section.today) {
                TodayView(day: day, showFeeds: { section = .feeds })
            }
            Tab("Feeds", systemImage: "dot.radiowaves.up.forward", value: Section.feeds) { FeedsView() }
            Tab("Saved", systemImage: "bookmark", value: Section.saved) { SavedView() }
            Tab(value: Section.search, role: .search) { SearchView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tint(.primary)
        .task(id: phase) {
            guard phase == .active else { return }
            day = Calendar.current.startOfDay(for: .now)
            await library.refreshIfStale()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            day = Calendar.current.startOfDay(for: .now)
        }
        #if DEBUG
        .task { await Demo.prepare(library) { section = $0 } }
        #endif
    }
}

#if DEBUG
/// Launch arguments that CI uses to take screenshots, e.g. `-starter YES -screen feeds`.
@MainActor
enum Demo {
    static var openFirst: Bool { UserDefaults.standard.bool(forKey: "openFirst") }
    static var showAdd: Bool { UserDefaults.standard.bool(forKey: "showAdd") }
    static var showText: Bool { UserDefaults.standard.bool(forKey: "showText") }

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
