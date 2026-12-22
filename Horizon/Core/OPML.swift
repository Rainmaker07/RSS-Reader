import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// The feed-list format every RSS app can import and export.
enum OPML {
    struct Entry: Equatable, Sendable {
        var title: String
        var url: String
        var siteURL: String?
        var folder: String
    }

    static func write(_ entries: [Entry]) -> String {
        func line(_ e: Entry, _ indent: String) -> String {
            let title = HTMLText.escape(e.title)
            let site = e.siteURL.map { " htmlUrl=\"\(HTMLText.escape($0))\"" } ?? ""
            return "\(indent)<outline type=\"rss\" text=\"\(title)\" title=\"\(title)\" xmlUrl=\"\(HTMLText.escape(e.url))\"\(site)/>\n"
        }
        var body = entries.filter { $0.folder.isEmpty }.map { line($0, "    ") }.joined()
        for (folder, group) in Dictionary(grouping: entries.filter { !$0.folder.isEmpty }, by: \.folder)
            .sorted(by: { $0.key < $1.key }) {
            let name = HTMLText.escape(folder)
            body += "    <outline text=\"\(name)\" title=\"\(name)\">\n"
            body += group.map { line($0, "      ") }.joined()
            body += "    </outline>\n"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>Horizon feeds</title></head>
          <body>
        \(body)  </body>
        </opml>

        """
    }

    static func read(_ data: Data) -> [Entry]? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), reader.isOPML else { return nil }
        return reader.entries
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var entries: [Entry] = []
        var isOPML = false
        private var folders: [String?] = []

        func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String] = [:]) {
            let name = el.lowercased()
            if name == "opml" { isOPML = true }
            guard name == "outline" else { return }
            let title = a["title"] ?? a["text"] ?? ""
            if let url = a["xmlUrl"] ?? a["xmlurl"], !url.isEmpty {
                let folder = folders.compactMap { $0 }.last ?? ""
                entries.append(Entry(title: title.isEmpty ? url : title, url: url, siteURL: a["htmlUrl"], folder: folder))
                folders.append(nil)
            } else {
                folders.append(title.isEmpty ? nil : title)
            }
        }

        func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
            if el.lowercased() == "outline" { folders.removeLast() }
        }
    }
}

struct OPMLDocument: FileDocument {
    static let type = UTType("org.opml.opml") ?? .xml
    static var readableContentTypes: [UTType] { [type, .xml] }
    static var writableContentTypes: [UTType] { [.xml] }
    var text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
