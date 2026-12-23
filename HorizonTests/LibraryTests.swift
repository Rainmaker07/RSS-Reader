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

    @Test func readsTheArticleOutOfAPage() async throws {
        let sentence = "The quick brown fox jumps over the lazy dog, again and again, all afternoon. "
        let paragraphs = String(repeating: "<p>\(String(repeating: sentence, count: 4))</p>", count: 6)
        let page = "<html><head><title>Fox</title></head><body><nav><a href='/'>Home</a></nav><article><h1>Fox</h1><div class='Breadcrumbs'><ol><li><a href='/'>Science section</a></li></ol></div>\(paragraphs)</article><footer>Legal</footer></body></html>"
        let full = try #require(await PageLoader.article(in: page, baseURL: URL(string: "https://example.com/fox")))
        #expect(full.words > 300)
        #expect(full.html.contains("quick brown fox"))
        #expect(!full.html.contains("Legal"))
        #expect(!full.html.contains("Science section"))
    }

    @Test func keepsTheFullStoryOnlyWhenItAddsSomething() throws {
        library.subscribe(to: found([item("a")]), folder: "")
        let a = try #require(article("a"))
        library.apply(FullArticle(html: "<p>Subscribe</p>", words: 20), to: a)
        #expect(a.fullHTML == nil)
        library.apply(FullArticle(html: "<p>Everything</p>", words: 500), to: a)
        #expect(ReaderPage.html(for: a, css: "", full: true).contains("Everything"))
        #expect(!ReaderPage.html(for: a, css: "").contains("Everything"))
        #expect(a.minutes == 2)
    }

    @Test func cutsThePageFooterAtTheCommentCount() {
        let story = "<p>\(String(repeating: "word ", count: 200))</p><p>Readers left 16 comments on it.</p>"
        let footer = "<div><a href='/c'><span>16</span> Comments</a></div><p>Follow topics and authors</p><ul><li>Someone</li><li></li></ul>"
        let cut = ReaderPage.removePageFooter(from: story + footer)
        #expect(cut.contains("Readers left 16 comments"))
        #expect(!cut.contains("Follow topics"))
        #expect(!cut.contains("<span>16</span>"))
        let above = "<p><a href='/c'>16 Comments</a></p>" + story
        #expect(ReaderPage.removePageFooter(from: above) == above)
    }

    @Test func leavesCommentaryOnOtherSitesAlone() {
        let elsewhere = URL(string: "https://www.apple.com/news")!
        #expect(!FullText.shouldFetch(link: elsewhere, feedWords: 200, siteURL: "https://daringfireball.net/"))
        #expect(FullText.shouldFetch(link: elsewhere, feedWords: 10, siteURL: "https://daringfireball.net/"))
        #expect(FullText.shouldFetch(link: URL(string: "https://www.bbc.com/news/1")!, feedWords: 200, siteURL: "https://www.bbc.co.uk/news"))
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
