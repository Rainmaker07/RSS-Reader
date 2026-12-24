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
        let page = "<html><head><title>Fox</title></head><body><nav><a href='/'>Home</a></nav><article><h1>Fox</h1><svg id='icon' viewBox='0 0 9 9' style='width:20px;height:20px'><path d='M0 0h9v9z'/></svg><svg id='chart' viewBox='0 0 9 9' style='width:300px;height:200px'><path d='M0 0h9v9z'/></svg><div class='Breadcrumbs'><ol><li><a href='/'>Science section</a></li></ol></div>\(paragraphs)</article><footer>Legal</footer></body></html>"
        let full = try #require(await PageLoader.article(in: page, baseURL: URL(string: "https://example.com/fox")))
        #expect(full.words > 300)
        #expect(full.html.contains("quick brown fox"))
        #expect(!full.html.contains("Legal"))
        #expect(!full.html.contains("Science section"))
        #expect(full.html.components(separatedBy: "<svg").count == 2)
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

    @Test func cutsThePageFooterAtTheCommentLine() async throws {
        let paragraph = "<p>\(String(repeating: "Words that make up a long enough story. ", count: 8))</p>"
        let story = String(repeating: paragraph, count: 6)
        for line in ["<a href='/c'><span>16</span> Comments</a>", "Comment on this article", "View all comments (3)"] {
            let page = "<html><head><title>Fox</title></head><body><article><h1>Fox</h1>\(story)<p>Readers left 16 comments on it.</p>\(paragraph)<p>\(line)</p><p>Follow topics and authors from this story.</p><ul><li>Someone else</li><li></li></ul></article></body></html>"
            let full = try #require(await PageLoader.article(in: page, baseURL: URL(string: "https://example.com/fox")))
            #expect(full.html.contains("Readers left 16 comments"))
            #expect(!full.html.contains("Follow topics"))
            #expect(!full.html.contains("Someone else"))
        }
    }

    @Test func joinsStoriesSplitIntoBlocks() async throws {
        let paragraph = "<p>\(String(repeating: "Words that make up a long enough story. ", count: 8))</p>"
        let page = "<html><head><title>Fox</title></head><body><article><h1>Fox</h1><div><div class='post-content wide'><p>It begins here, \(paragraph.dropFirst(3))\(paragraph)</div></div><div>Advert</div><div><div class='post-content'>\(String(repeating: paragraph, count: 9))</div></div></article><div><div class='post-content'><p>A comment by someone, \(paragraph.dropFirst(3))</div></div></body></html>"
        let full = try #require(await PageLoader.article(in: page, baseURL: URL(string: "https://example.com/fox")))
        #expect(full.html.contains("It begins here"))
        #expect(!full.html.contains("A comment by someone"))
        #expect(!full.html.contains("data-horizon"))
    }

    @Test func startsTheStoryWhereTheFeedDoes() async throws {
        let filler = String(repeating: "Words that make up a long enough story. ", count: 8)
        let dek = "<p>To win a bet the maker drove one straight to a buyer at home.</p>"
        let opening = "A new cab drove itself to the home of a buyer in the city today."
        let page = "<html><head><title>Cab</title></head><body><article><h1>Cab</h1>\(dek)\(dek)<p>by Sam Writer</p><p>Dec 23, 2026</p><p>Sam Writer</p><p>is an editor with many years of experience who covers cars, trains and planes for the site.</p><p>\(opening) \(filler)</p><p>\(filler)</p><p>\(filler)</p></article></body></html>"
        let full = try #require(await PageLoader.article(in: page, baseURL: URL(string: "https://example.com/cab"), feed: "<p>\(opening)</p>", title: "Cab"))
        let text = HTMLText.plain(full.html)
        #expect(text.hasPrefix("A new cab drove itself"))
        // Without a feed line to go by, repeats and bylines still go.
        let loose = try #require(await PageLoader.article(in: page, baseURL: URL(string: "https://example.com/cab")))
        let other = HTMLText.plain(loose.html)
        #expect(other.components(separatedBy: "To win a bet").count == 2)
        #expect(!other.contains("by Sam Writer") && !other.contains("Dec 23, 2026"))
    }

    @Test func keepsEveryLineTheFeedHad() async throws {
        let filler = String(repeating: "Words that make up a long enough story. ", count: 8)
        let page = "<html><head><title>Fox</title></head><body><article><h1>Fox</h1><p>The council voted on Tuesday to close the old bridge. \(filler)</p><p>Work starts in the spring of next year. \(filler)</p><p>\(filler)</p></article></body></html>"
        let feed = "<p>A summary written only for the feed.</p><p>The council voted on Tuesday to close the old bridge.</p><ul><li><a href='https://shop.example'>$59.99 at the shop</a></li></ul><p>Work starts in the spring of next year.</p><p>A closing line that only the feed has.</p><p>Read the full story at The Example.</p>"
        let full = try #require(await PageLoader.article(in: page, baseURL: URL(string: "https://example.com/fox"), feed: feed, title: "Fox"))
        let text = HTMLText.plain(full.html)
        let order = ["A summary written only", "The council voted", "$59.99 at the shop", "Work starts", "A closing line"]
            .compactMap { text.range(of: $0)?.lowerBound }
        #expect(order.count == 5 && order == order.sorted())
        #expect(text.components(separatedBy: "The council voted").count == 2)
        #expect(!text.contains("Read the full story"))
        #expect(full.page?.contains("A summary written only") == false)
    }

    @Test func showsAStoryOnceAcrossFeeds() throws {
        func feed(_ path: String, _ items: [ParsedItem]) -> FoundFeed {
            FoundFeed(url: URL(string: "https://example.com/\(path)")!, feed: ParsedFeed(title: path, items: items))
        }
        var trade = item("trade")
        trade.link = "https://example.com/trade?source=mlb"
        var other = item("other")
        other.link = "https://example.com/other?p=2"
        library.subscribe(to: feed("mlb", [trade, other]), folder: "")
        library.markRead(articles.filter { $0.title == "trade" })
        trade.link = "https://example.com/trade?source=dodgers"
        library.subscribe(to: feed("mlb/dodgers", [trade]), folder: "")
        let all = articles.sorted { $0.feedURL < $1.feedURL }.oncePerStory
        #expect(all.count == 2)
        let shown = try #require(all.first { $0.title == "trade" })
        #expect(shown.feedTitle == "mlb/dodgers" && shown.isRead)
        library.toggleSaved(shown)
        let saved = articles.filter { $0.title == "trade" }.map(\.isSaved)
        #expect(saved == [true, true])
        library.markRead([shown], false)
        let read = articles.filter { $0.title == "trade" }.map(\.isRead)
        #expect(read == [false, false])
        #expect(Article.storyKey(link: "https://example.com/a?p=1") != Article.storyKey(link: "https://example.com/a?p=2"))
    }

    @Test func storiesSharingALinkInOneFeedStayApart() {
        var one = item("one"), two = item("two"), three = item("three")
        one.link = "https://example.com/live"
        two.link = one.link
        three.link = "https://example.com/"
        let feed = library.subscribe(to: found([one, two, three]), folder: "")
        #expect(articles.oncePerStory.count == 3)
        library.markRead(articles.filter { $0.title == "one" })
        #expect(articles.filter(\.isRead).map(\.title) == ["one"])
        // A home page says nothing about which story it is.
        var four = item("four")
        four.link = three.link
        library.merge(found([one, two, three, four]).feed, into: feed)
        #expect(articles.oncePerStory.count == 4)
    }

    @Test func refreshingUnchangedStoriesWritesNothing() throws {
        var story = item("a")
        story.link = "https://example.com/a"
        story.image = "https://example.com/a.jpg"
        let feed = library.subscribe(to: found([story, item("b")]), folder: "")
        library.merge(found([story, item("b")]).feed, into: feed)
        #expect(!container.mainContext.hasChanges)
    }

    /// Lists read only part of each story, from a real file as on a phone.
    @Test func listsLoadTheRestOfAStoryWhenAsked() throws {
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).store")
        let stored = try ModelContainer(for: Feed.self, Article.self, configurations: ModelConfiguration(url: file))
        Library(context: stored.mainContext).subscribe(to: found([item("a")]), folder: "")
        let fresh = ModelContext(stored)
        let list = try fresh.fetch(FetchDescriptor<Article>.list(#Predicate<Article> { !$0.isRead }))
        let story = try #require(list.first)
        #expect(story.title == "a" && story.words == 2)
        story.isRead = true
        try fresh.save()
        #expect(story.html == "<p>Hello there</p>" && story.text == "Hello there")
        let again = try ModelContext(stored).fetch(FetchDescriptor<Article>())
        #expect(again.first?.html == "<p>Hello there</p>" && again.first?.isRead == true)
    }

    @Test func readerPageDropsAMenuButKeepsLists() {
        let a = Article(uid: "1", feedURL: "f", published: .now)
        let long = String(repeating: "word ", count: 20)
        a.html = "<ol><li><a href='/s'>Science</a></li><li>Here</li></ol><ul><li><a href='/t'>Archive</a></li></ul><ul><li>Plain point</li></ul><p>\(long)</p><ul><li><a href='/k'>Kept link</a></li></ul>"
        let page = ReaderPage.html(for: a, css: "")
        #expect(!page.contains("Science") && !page.contains("Archive"))
        #expect(page.contains("Plain point") && page.contains("Kept link"))
    }

    @Test func refreshKeepsTheFullStoryUntilItIsReadAgain() throws {
        let feed = library.subscribe(to: found([item("a")]), folder: "")
        let a = try #require(article("a"))
        library.apply(FullArticle(html: "<p>Everything</p>", words: 500), to: a)
        var changed = item("a")
        changed.html = "<p>Hello again there</p>"
        library.merge(found([changed]).feed, into: feed)
        #expect(a.fullHTML != nil && a.fullVersion != FullText.version)
        library.apply(FullArticle(html: "<p>Newer</p>", words: 400), to: a)
        #expect(a.fullHTML == "<p>Newer</p>" && a.fullVersion == FullText.version)
    }

    @Test func recognisesPagesThatAreNotTheStory() {
        let teaser = "Samsung induction cooktop warns before water boils over"
        #expect(!FullText.isAbout(teaser, page: "We value your privacy. Accept cookies from our partners to continue."))
        #expect(FullText.isAbout(teaser, page: "The induction cooktop from Samsung listens for water and warns you."))
    }

    @Test func importRepairsAddresses() {
        #expect(library.importFeeds([.init(title: "A", url: "feed://a.example/feed", siteURL: nil, folder: "")]) == 1)
        #expect(library.feeds.first?.url == "https://a.example/feed")
    }

    @Test func leavesCommentaryOnOtherSitesAlone() {
        let elsewhere = URL(string: "https://www.apple.com/news")!
        #expect(!FullText.shouldFetch(link: elsewhere, feedWords: 200, siteURL: "https://daringfireball.net/"))
        #expect(!FullText.shouldFetch(link: elsewhere, feedWords: 40, siteURL: "https://daringfireball.net/"))
        #expect(FullText.shouldFetch(link: elsewhere, feedWords: 1, siteURL: "https://news.example/"))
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

    @Test func readerPageDropsASecondHeadline() {
        let a = Article(uid: "1", feedURL: "f", published: .now)
        a.title = "Right"
        a.html = "<div><p class='label'>5 min read</p><h1 class='x'>Wrong</h1></div><p>\(String(repeating: "word ", count: 80))</p><h1>Part two</h1>"
        let page = ReaderPage.html(for: a, css: "")
        #expect(page.contains("<h1>Right</h1>") && page.contains("<h1>Part two</h1>"))
        #expect(!page.contains("Wrong") && !page.contains("5 min read"))
    }

    @Test func readerPageEscapesAndRemovesLeadPicture() {
        let a = Article(uid: "1", feedURL: "f", published: .now)
        a.title = "<script>x</script>"
        a.image = "https://example.com/a.jpg"
        a.html = "<img src=\"https://example.com/a.jpg\"><script>bad()</script><button>Menu</button><p class=\"x\" style=\"color:#000\">Body</p><iframe src=\"https://video.example/1\"></iframe>"
        let page = ReaderPage.html(for: a, css: "")
        #expect(page.components(separatedBy: "a.jpg").count == 2)
        #expect(!page.contains("<script"))
        #expect(!page.contains("<iframe") && !page.contains("Menu"))
        #expect(page.contains("<p class=\"x\">Body</p>"))
        #expect(page.contains("href=\"https://video.example/1\""))
    }
}
