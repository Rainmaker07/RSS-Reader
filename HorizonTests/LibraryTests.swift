import Foundation
import SwiftData
import Testing
@testable import Horizon

@MainActor
struct LibraryTests {
    let container: ModelContainer
    let library: Library

    init() throws {
        container = try ModelContainer(for: Feed.self, Article.self, Highlight.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = Library(container: container)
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

    @Test func choicesAreValidAndRecogniseFeedsAddedByHand() throws {
        let choices = FeedGroup.all.flatMap(\.feeds)
        #expect(Set(choices.map(\.url)).count == choices.count)
        for choice in choices {
            #expect(FeedClient.normalize(choice.url)?.absoluteString == choice.url)
            #expect(choice.site == nil || choice.matches(choice.url + "?x=1"))
        }
        let reactor = try #require(choices.first { $0.title == "Reactor" })
        #expect(reactor.matches("https://www.reactormag.com/feed"))
        #expect(!reactor.matches("https://notreactormag.com/feed"))
        // Team and league share a site, so only the exact address counts.
        let mlb = try #require(choices.first { $0.title == "MLB" })
        #expect(!mlb.matches("https://www.nytimes.com/athletic/rss/mlb/dodgers/"))
    }

    @Test func importSkipsDuplicates() {
        let entry = OPML.Entry(title: "A", url: "https://a.example/feed", siteURL: nil, folder: "X")
        #expect(library.importFeeds([entry, entry]) == 1)
        #expect(library.importFeeds([entry]) == 0)
    }

    // MARK: Refreshing in the background

    @Test func backgroundRefreshKeepsWhatTheReaderDidMeanwhile() async throws {
        let feed = library.subscribe(to: found([item("a"), item("b")]), folder: "")
        feed.notifies = true
        library.save()
        let a = try #require(article("a"))
        let planner = await FeedPlanner.make(container)
        let fresh = found([item("a", title: "Better title"), item("c"), item("d", title: "Football tonight")]).feed
        let plan = try #require(await planner.plan(fresh, for: feed.url, mute: Mute(["football"])))
        // The reader opens a story before the refresh has been stored.
        library.markRead([a])
        library.toggleSaved(a)
        library.store([(feed.url, .fresh(fresh, etag: "1", lastModified: nil), plan)])
        #expect(library.news == [.init(feedTitle: "Example", titles: ["c"], firstUID: feed.url + "|c")])
        #expect(articles.count == 4)
        #expect(a.title == "Better title" && a.isRead && a.isSaved)
        #expect(feed.etag == "1" && article("c")?.feed === feed)
        #expect(article("Football tonight")?.isMuted == true && article("c")?.isMuted == false)

        let counts = LibraryCounts.make(in: container)
        #expect(counts.unread == 2 && counts.perFeed[feed.url] == 2 && counts.slowFeeds.isEmpty)
        await library.updateMuted()
        #expect(article("Football tonight")?.isMuted == false)
        #expect(LibraryCounts.make(in: container).unread == 3)
        // Nothing new means nothing to store.
        let again = try #require(await FeedPlanner.make(container).plan(fresh, for: feed.url, mute: Mute([])))
        #expect(again.stories.isEmpty)
    }

    @Test func aFeedRemovedWhileRefreshingStaysAway() async throws {
        let feed = library.subscribe(to: found([item("a")]), folder: "")
        let url = feed.url, fresh = found([item("a", title: "Changed"), item("b")]).feed
        library.store([(url, .failed("Broken"), nil)])
        #expect(feed.lastError == "Broken" && articles.count == 1)
        let plan = try #require(await FeedPlanner.make(container).plan(fresh, for: url, mute: Mute([])))
        library.unsubscribe(feed)
        library.store([(url, .fresh(fresh, etag: nil, lastModified: nil), plan)])
        #expect(articles.isEmpty && library.feeds.isEmpty)
    }

    @Test func onlyFeedsThatPostRarelyAreSlow() {
        func add(_ name: String, _ ages: [Double]) {
            let items = ages.enumerated().map { item("\(name)\($0)", daysAgo: $1) }
            library.subscribe(to: FoundFeed(url: URL(string: "https://\(name).example/feed")!, feed: ParsedFeed(title: name, items: items)), folder: "")
        }
        add("busy", (0..<10).map { Double($0) / 8 })
        add("essays", [0, 4, 9, 15, 22])
        add("new", [0.5])
        #expect(LibraryCounts.make(in: container).slowFeeds == ["https://essays.example/feed", "https://new.example/feed"])
    }

    // MARK: Tidying

    @Test func unsavedStoriesOfARemovedFeedGoAway() throws {
        let feed = library.subscribe(to: found([item("a"), item("b")]), folder: "")
        let a = try #require(article("a"))
        library.toggleSaved(a)
        library.unsubscribe(feed)
        library.tidy([])
        #expect(articles.count == 1)
        library.toggleSaved(a)
        library.tidy([])
        library.save()
        #expect(articles.isEmpty)
    }

    @Test func oldUnreadStoriesGoOnceTheFeedDropsThem() throws {
        let feed = library.subscribe(to: found([item("x")]), folder: "")
        library.merge(found([item("x"), item("old", daysAgo: 100), item("newer", daysAgo: 70)]).feed, into: feed)
        #expect(article("old")?.isRead == false)
        library.merge(found([item("x")]).feed, into: feed)
        library.save()
        #expect(Set(articles.map(\.title)) == ["x", "newer"])
    }

    @Test func undatedStoriesOfANewFeedDontFillToday() throws {
        let items = (0..<12).map { ParsedItem(id: "\($0)", title: "\($0)", html: "<p>Text</p>") }
        let feed = library.subscribe(to: found(items), folder: "")
        #expect(articles.allSatisfy { $0.published < .now.addingTimeInterval(-86_400) })
        #expect(articles.filter { !$0.isRead }.count == 10)
        let first = try #require(article("0")), second = try #require(article("1"))
        #expect(first.published > second.published)
        library.merge(found(items + [ParsedItem(id: "n", title: "n", html: "<p>Text</p>")]).feed, into: feed)
        let new = try #require(article("n"))
        #expect(new.published > .now.addingTimeInterval(-60))
    }

    @Test func markingAllAsReadCanBeUndone() throws {
        library.subscribe(to: found([item("a"), item("b"), item("c")]), folder: "")
        library.markRead([try #require(article("a"))])
        library.markAllRead(articles)
        #expect(articles.allSatisfy { $0.isRead })
        #expect(library.notice?.text == "2 stories marked as read")
        library.notice?.undo?()
        #expect(Set(articles.filter { !$0.isRead }.map(\.title)) == ["b", "c"])
    }

    // MARK: Reading

    @Test func highlightsKeepTheirStory() throws {
        let feed = library.subscribe(to: found([item("a"), item("b")]), folder: "")
        library.highlight(try #require(article("a")), quote: "Hello", occurrence: 0)
        library.unsubscribe(feed)
        library.tidy([])
        #expect(articles.map(\.title) == ["a"])
        let mark = try #require(try container.mainContext.fetch(FetchDescriptor<Highlight>()).first)
        #expect(mark.asText.contains("Hello") && mark.articleTitle == "a")
        library.remove(mark)
        library.tidy([])
        library.save()
        #expect(articles.isEmpty)
    }

    @Test func readingTimeWaitsForTheWholeStory() throws {
        library.subscribe(to: found([item("a")]), folder: "")
        let a = try #require(article("a"))
        #expect(a.minutes == nil)
        library.apply(FullArticle(html: "<p>Everything</p>", words: 2300), to: a)
        #expect(a.minutes == 10)
        #expect(LibraryCounts.make(in: container).longReads == 1)
    }

    @Test func mutesWholeWordsOnly() {
        let mute = Mute(["War", "São Paulo", " "])
        #expect(mute.hides(title: "The war goes on", text: ""))
        #expect(mute.hides(title: "News", text: "From sao paulo today"))
        #expect(!mute.hides(title: "A warm award", text: ""))
        #expect(!Mute([]).hides(title: "Anything", text: ""))
    }

    @Test func settlesOnlyOnceAnOpenPageStopsGrowing() {
        var open = Settled(needed: 300)
        let isDoneAtOnce = open.add(.init(words: 200, isPaid: false))
        #expect(!isDoneAtOnce)
        for _ in 0..<4 {
            let isDone = open.add(.init(words: 500, isPaid: false))
            #expect(!isDone)
        }
        let isDone = open.add(.init(words: 500, isPaid: false))
        #expect(isDone)
        var paid = Settled(needed: 300)
        let results = (0..<10).map { _ in paid.add(.init(words: 500, isPaid: true)) }
        #expect(!results.contains(true))
    }

    @Test func videosBecomePreviews() {
        let a = Article(uid: "1", feedURL: "f", published: .now)
        a.html = "<p>Look</p><iframe src=\"https://www.youtube.com/embed/abcdefghijk?rel=0\"></iframe>"
        let page = ReaderPage.html(for: a, css: "")
        #expect(page.contains("https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg"))
        #expect(page.contains("href=\"https://www.youtube.com/watch?v=abcdefghijk\""))
    }

    // MARK: Today

    @Test func todayShowsEveryStoryOnceAndHoldsBackBusyFeeds() {
        let day = Calendar.current.startOfDay(for: .now)
        func story(_ feed: String, _ n: Int, picture: Bool = false) -> Article {
            let a = Article(uid: "\(feed)|\(n)", feedURL: feed, published: day.addingTimeInterval(Double(-n)))
            a.image = picture ? "https://example.com/\(n).jpg" : nil
            return a
        }
        let stories = (0..<20).map { story("bbc", $0, picture: $0 == 3) } + [story("nasa", 1), story("blog", 2)]
        let older = (0..<4).map { story("aeon", 90_000 + $0) }
        let folders = ["bbc": "News", "nasa": "Space"]
        let page = TodayPage(stories: stories, older: older, day: day, folders: folders, hasPictures: true, isWhole: true)
        #expect(page.lead?.uid == "bbc|3")
        #expect(page.today.filter { $0.feedURL == "bbc" }.count == 2)
        #expect(page.worthYourTime.count == 2)
        #expect(page.shelves.map(\.folder) == ["News"] && page.shelves[0].stories.count == 8)
        #expect(page.shelves[0].hidden > 0)
        #expect(Set(page.uids).count == page.uids.count)

        let compact = TodayPage(stories: stories, older: [], day: day, folders: folders, hasPictures: false, isWhole: true)
        #expect(compact.lead == nil && compact.shelves.isEmpty)
        #expect(compact.more.map(\.count) == [12])
        let one = TodayPage(stories: stories, older: older, day: day, folders: folders, hasPictures: true, isWhole: false)
        #expect(one.uids.count == stories.count && one.worthYourTime.isEmpty)
    }

    @Test func remembersPagesWithNothingMore() throws {
        library.subscribe(to: found([item("a")]), folder: "")
        let a = try #require(article("a"))
        library.apply(FullArticle(html: "<p>Subscribe</p>", words: 20), to: a)
        #expect(a.fullVersion == FullText.version && library.isSettled(a))
        // Signing in may open it up.
        library.lookAgain()
        #expect(a.fullVersion == 0 && !library.isSettled(a))
    }

    @Test func highlightingTwiceAndRemovedFeeds() throws {
        let feed = library.subscribe(to: found([item("a")]), folder: "")
        let a = try #require(article("a"))
        library.highlight(a, quote: "Hello", occurrence: 0)
        library.highlight(a, quote: "Hello", occurrence: 0)
        #expect(try library.context.fetchCount(FetchDescriptor<Highlight>()) == 1)
        library.unsubscribe(feed)
        #expect(a.isRead && a.feed == nil)
        #expect(LibraryCounts.make(in: container).unread == 0)
    }

    // MARK: Other apps

    @Test func sharedFeedsArrive() {
        SharedStore.remove(.inbox)
        #expect(SharedFeed.add(SharedFeed(title: "A", url: "https://a.example/feed")))
        #expect(SharedFeed.add(SharedFeed(title: "A", url: "https://a.example/feed")))
        #expect(library.importSharedFeeds())
        #expect(library.feeds.map(\.title) == ["A"])
        #expect(!library.importSharedFeeds())
    }

    @Test func storyAddressesSurviveTheTrip() {
        let uid = "https://example.com/feed?a=1&b=2|https://example.com/?p=3#x+y"
        #expect(StoryAddress.uid(in: StoryAddress.url(uid: uid)) == uid)
        #expect(StoryAddress.uid(in: URL(string: "https://example.com/story?uid=1")!) == nil)
    }

    @Test func findsTheSharpestIcon() {
        let html = "<link rel='icon' href='/s.svg'><link rel='shortcut icon' href='/16.png'><link rel='icon' sizes='192x192' href='/192.png'><link rel='apple-touch-icon' href='/touch.png'><link rel='stylesheet' href='/a.css'>"
        #expect(FeedIconLinks.links(in: html, base: URL(string: "https://example.com")!).map(\.path) == ["/192.png", "/touch.png", "/16.png"])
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
