import Foundation
import SwiftData
import Testing
@testable import Horizon

@MainActor
struct LibraryTests {
    let container: ModelContainer
    let library: Library

    init() throws {
        container = try ModelContainer(for: Feed.self, Article.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = Library(context: container.mainContext)
    }

    private func found(_ items: [ParsedItem]) -> FoundFeed {
        FoundFeed(url: URL(string: "https://example.com/feed")!, feed: ParsedFeed(title: "Example", items: items))
    }
    private func item(_ id: String, daysAgo: Double = 0, title: String? = nil) -> ParsedItem {
        ParsedItem(id: id, title: title ?? id, html: "<p>Hello there</p>", published: .now.addingTimeInterval(-daysAgo * 86_400))
    }
    private var articles: [Article] { (try? container.mainContext.fetch(FetchDescriptor<Article>())) ?? [] }
    private func article(_ title: String) -> Article? { articles.first { $0.title == title } }

    @Test func newFeedKeepsOldStoriesRead() {
        library.subscribe(to: found([item("new"), item("old", daysAgo: 30)]), folder: "Design")
        #expect(article("new")?.isRead == false)
        #expect(article("old")?.isRead == true)
        #expect(article("new")?.words == 2)
        library.subscribe(to: found([]), folder: "")
        #expect(library.feeds.count == 1)
    }

    @Test func refreshUpdatesWithoutLosingState() throws {
        let feed = library.subscribe(to: found([item("a"), item("b")]), folder: "")
        let a = try #require(article("a"))
        library.markRead([a])
        library.toggleSaved(a)
        library.merge(found([item("a", title: "Better title"), item("c", daysAgo: 30)]).feed, into: feed)
        #expect(articles.count == 3)
        #expect(a.title == "Better title" && a.isRead && a.isSaved)
        #expect(article("c")?.isRead == false)
    }

    @Test func tidiesOnlyDroppedReadStories() throws {
        let feed = library.subscribe(to: found([item("gone", daysAgo: 90), item("kept", daysAgo: 90), item("saved", daysAgo: 90)]), folder: "")
        library.toggleSaved(try #require(article("saved")))
        library.merge(found([item("kept", daysAgo: 90)]).feed, into: feed)
        try container.mainContext.save()
        #expect(Set(articles.map(\.title)) == ["kept", "saved"])
    }

    @Test func removingAFeedKeepsSavedStories() throws {
        let feed = library.subscribe(to: found([item("a"), item("b")]), folder: "")
        library.toggleSaved(try #require(article("a")))
        library.unsubscribe(feed)
        #expect(articles.map(\.title) == ["a"])
        #expect(library.feeds.isEmpty)
        library.subscribe(to: found([item("a"), item("b")]), folder: "")
        #expect(articles.count == 2)
        #expect(article("a")?.isSaved == true && article("a")?.feed != nil)
    }

    @Test func changedIdentifierDoesNotRepeatAStory() throws {
        var story = item("1#0", title: "Same")
        story.link = "https://example.com/1"
        let feed = library.subscribe(to: found([story]), folder: "")
        library.markRead(articles)
        story.id = "1#1"
        library.merge(found([story]).feed, into: feed)
        #expect(articles.count == 1 && articles[0].isRead)
    }

    @Test func importSkipsDuplicates() {
        let entry = OPML.Entry(title: "A", url: "https://a.example/feed", siteURL: nil, folder: "X")
        #expect(library.importFeeds([entry, entry]) == 1)
        #expect(library.importFeeds([entry]) == 0)
    }

    @Test func readerPageEscapesAndRemovesLeadPicture() {
        let a = Article(uid: "1", feedURL: "f", published: .now)
        a.title = "<script>x</script>"
        a.image = "https://example.com/a.jpg"
        a.html = "<img src=\"https://example.com/a.jpg\"><script>bad()</script><p>Body</p><iframe src=\"https://video.example/1\"></iframe>"
        let page = ReaderPage.html(for: a, css: "")
        #expect(page.components(separatedBy: "a.jpg").count == 2)
        #expect(!page.contains("<script"))
        #expect(!page.contains("<iframe"))
        #expect(page.contains("href=\"https://video.example/1\""))
    }
}
