import Foundation
import Testing
@testable import Horizon

private let base = URL(string: "https://example.com/feed")!
private func parse(_ s: String) -> ParsedFeed? { FeedParser.parse(Data(s.utf8), url: base) }

struct ParserTests {
    @Test func rss() throws {
        let feed = try #require(parse("""
        <?xml version="1.0"?><rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:atom="http://www.w3.org/2005/Atom">
        <channel><title>Field &amp; Letters</title><link>https://example.com</link><atom:link href="https://example.com/feed" rel="self"/>
        <image><title>Logo</title><link>https://logo.example</link></image>
        <item><title>Salt &amp;amp; light</title><link>/one</link><guid>1</guid><dc:creator>Ingrid</dc:creator>
        <pubDate>Tue, 22 Dec 2026 09:30:00 +0100</pubDate><description>Short</description>
        <content:encoded><![CDATA[<p>Longer <b>text</b></p><img src="/pixel.gif" width="1"><img src="/a.jpg?x=1&amp;y=2">]]></content:encoded></item>
        </channel></rss>
        """))
        #expect(feed.title == "Field & Letters")
        #expect(feed.siteURL == "https://example.com")
        let item = try #require(feed.items.first)
        #expect(item.title == "Salt & light")
        #expect(item.link == "https://example.com/one")
        #expect(item.author == "Ingrid")
        #expect(item.html.hasPrefix("<p>Longer"))
        #expect(item.image == "https://example.com/a.jpg?x=1&y=2")
        #expect(item.published == Date(timeIntervalSince1970: 1_797_928_200))
    }

    @Test func atomWithXHTML() throws {
        let feed = try #require(parse("""
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Orbital</title><link rel="self" href="https://example.com/atom"/><link href="https://example.com/"/>
        <entry><id>tag:1</id><title>Rings</title><link rel="alternate" href="https://example.com/rings"/>
        <author><name>Noor</name></author><updated>2026-12-22T10:00:00Z</updated><published>2026-12-21T10:00:00.123Z</published>
        <content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml"><p>A <em>slow</em> &lt;song&gt;</p></div></content></entry></feed>
        """))
        let item = try #require(feed.items.first)
        #expect(feed.siteURL == "https://example.com/")
        #expect(item.author == "Noor")
        #expect(item.link == "https://example.com/rings")
        #expect(item.html.contains("<p>A <em>slow</em> &lt;song&gt;</p>"))
        #expect(HTMLText.plain(item.html) == "A slow <song>")
        #expect(abs(try #require(item.published).timeIntervalSince1970 - 1_797_847_200.123) < 0.01)
    }

    @Test func jsonFeed() throws {
        let feed = try #require(parse("""
        {"version":"https://jsonfeed.org/version/1.1","title":"Plain","home_page_url":"https://example.com",
        "items":[{"id":7,"url":"https://example.com/7","title":"A < B","content_text":"One\\n\\nTwo","date_published":"2026-12-22T10:00:00+01:00"}]}
        """))
        let item = try #require(feed.items.first)
        #expect(item.id == "7")
        #expect(item.title == "A < B")
        #expect(item.html == "<p>One</p><p>Two</p>")
        #expect(item.published != nil)
    }

    @Test func thumbnailsAndTruncatedFeeds() throws {
        let feed = try #require(parse("""
        <rss xmlns:media="http://search.yahoo.com/mrss/"><channel><title>T</title>
        <item><title>One</title><guid>1</guid><media:thumbnail url="https://example.com/t.jpg"/></item><item><title>Two
        """))
        #expect(feed.items.count == 1)
        #expect(feed.items[0].image == "https://example.com/t.jpg")
    }

    @Test func dropsRepeatsAndPrefersWidePictures() throws {
        let feed = try #require(parse("""
        <rss xmlns:media="http://search.yahoo.com/mrss/"><channel><title>T</title>
        <item><title>One</title><link>https://example.com/1</link><guid>1#0</guid><media:thumbnail width="240" url="https://example.com/s.jpg"/><media:content medium="image" width="1200" url="https://example.com/l.jpg"/></item>
        <item><title>One</title><link>https://example.com/1</link><guid>1#1</guid></item>
        <item><title>Two</title><link>https://example.com/1</link><guid>2</guid></item></channel></rss>
        """))
        #expect(feed.items.map(\.title) == ["One", "Two"])
        #expect(feed.items[0].image == "https://example.com/l.jpg" && feed.items[0].imageWidth == 1200)
    }

    @Test func unlabelledPicturesAndLeadingBlankLines() throws {
        let feed = try #require(parse("""

        <?xml version="1.0"?><rss xmlns:media="http://search.yahoo.com/mrss/"><channel><title>T</title>
        <item><title>One</title><guid>1</guid><media:content width="460" url="https://example.com/p.jpg?width=460"/></item></channel></rss>
        """))
        #expect(feed.items[0].image == "https://example.com/p.jpg?width=460" && feed.items[0].imageWidth == 460)
        #expect(HTMLText.firstImage(in: "<img data-src='/real.jpg' src='data:image/gif;base64,x'>", base: base) == "https://example.com/real.jpg")
        #expect(HTMLText.wordCount("你好世界") == 3)
    }

    @Test func mendsLooseAmpersands() throws {
        let feed = try #require(parse("""
        <rss><channel><title>Salt & light</title>
        <item><title>One&nbsp;more</title><link>https://example.com/?a=1&b=2</link><guid>1</guid><description><![CDATA[<b>R&D</b>]]></description></item>
        <item><title>Two &amp; three &#8217;</title><guid>2</guid></item></channel></rss>
        """))
        #expect(feed.title == "Salt & light")
        #expect(feed.items.map(\.title) == ["One more", "Two & three ’"])
        #expect(feed.items[0].link == "https://example.com/?a=1&b=2")
        #expect(HTMLText.plain(feed.items[0].html) == "R&D")
    }

    @Test func rejectsWebPages() {
        #expect(parse("<!doctype html><html><body><p>Hello</p></body></html>") == nil)
        #expect(parse("{\"hello\":1}") == nil)
        #expect(parse("") == nil)
    }

    @Test(arguments: ["Tue, 22 Dec 2026 08:30:00 GMT", "2026-12-22T08:30:00Z", "2026-12-22T09:30:00+01:00", "22 Dec 2026 08:30:00 +0000"])
    func dates(_ text: String) {
        #expect(FeedDate.parse(text) == Date(timeIntervalSince1970: 1_797_928_200))
    }

    @Test func entities() {
        #expect(HTMLText.decodeEntities("&#8217;&#x2019;&amp;lt; &unknown; AT&T") == "’’&lt; &unknown; AT&T")
        #expect(HTMLText.plain("<style>p{}</style><p>One</p><p>Two&nbsp;x</p>") == "One Two x")
        #expect(HTMLText.decodeEntities("It&#146;s &") == "It’s &")
    }

    @Test func discoversLinks() {
        let html = """
        <link rel="alternate" type="application/rss+xml" href="/comments/feed"><link type='application/atom+xml' rel='alternate' href='/atom.xml'>
        <link rel="stylesheet" href="/x.css">
        """
        #expect(FeedClient.links(in: html, base: base).map(\.absoluteString) == ["https://example.com/atom.xml", "https://example.com/comments/feed"])
    }

    @Test func normalizesAddresses() {
        #expect(FeedClient.normalize(" example.com ")?.absoluteString == "https://example.com")
        #expect(FeedClient.normalize("feed://example.com/rss")?.absoluteString == "https://example.com/rss")
        #expect(FeedClient.normalize("feed:https://example.com/rss")?.absoluteString == "https://example.com/rss")
        #expect(FeedClient.normalize("file:///etc/hosts") == nil)
        #expect(FeedClient.normalize("hello") == nil)
    }

    @Test func opmlRoundTrip() throws {
        let entries = [OPML.Entry(title: "A & \"B\"", url: "https://a.example/?x=1&y=2", siteURL: "https://a.example", folder: ""),
                       OPML.Entry(title: "C", url: "https://c.example", siteURL: nil, folder: "Design <3")]
        #expect(OPML.read(Data(OPML.write(entries).utf8)) == entries)
        #expect(OPML.read(Data("<html></html>".utf8)) == nil)
    }
}
