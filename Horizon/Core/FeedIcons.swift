import CryptoKit
import Observation
import UIKit

/// Each site's own icon, fetched from the site itself. No icon service learns what you read.
@MainActor
@Observable
final class FeedIcons {
    static let shared = FeedIcons()
    private var images: [String: UIImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    func image(for feedURL: String) -> UIImage? { images[feedURL] }

    func load(_ feeds: [Feed]) {
        let wanted = feeds.filter { asked.insert($0.url).inserted }.map { (key: $0.url, site: $0.siteURL) }
        guard !wanted.isEmpty else { return }
        Task {
            // Icons already on the iPhone all appear at once.
            let stored = await Task.detached(priority: .userInitiated) {
                Dictionary(wanted.compactMap { feed in IconFile.read(feed.key).map { (feed.key, $0) } }, uniquingKeysWith: { a, _ in a })
            }.value
            if !stored.isEmpty { images.merge(stored) { $1 } }
            for feed in wanted where stored[feed.key] == nil {
                guard let page = URL(string: feed.site ?? feed.key) else { continue }
                let key = feed.key
                let icon = await Task.detached(priority: .utility) { await IconFile.find(key, page: page) }.value
                if let icon { images[key] = icon }
            }
        }
    }
}

private enum IconFile {
    private static let folder: URL = {
        let folder = URL.cachesDirectory.appending(path: "Icons")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private static func file(_ key: String) -> URL {
        folder.appending(path: SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    static func read(_ key: String) -> UIImage? {
        (try? Data(contentsOf: file(key))).flatMap(UIImage.init(data:)).map { $0.preparingForDisplay() ?? $0 }
    }

    static func find(_ key: String, page: URL) async -> UIImage? {
        let file = Self.file(key)
        // An empty file means the site had none. Ask again after a week.
        if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           date > .now.addingTimeInterval(-7 * 86_400) { return nil }
        var request = URLRequest(url: page)
        request.setValue("text/html,*/*;q=0.5", forHTTPHeaderField: "Accept")
        let home = try? await FeedClient.get(request)
        let base = home?.1.url ?? page
        // Some pages put a lot of styling before their icons.
        var addresses = home.map { FeedIconLinks.links(in: String(decoding: $0.0.prefix(2_000_000), as: UTF8.self), base: base) } ?? []
        for path in ["/apple-touch-icon.png", "/favicon.ico"] {
            if let url = URL(string: path, relativeTo: base)?.absoluteURL, !addresses.contains(url) { addresses.append(url) }
        }
        for address in addresses.prefix(5) {
            guard let data = await ImageStore.download(address), let image = ImageStore.shrink(data, to: 120),
                  // Smaller ones look worse than the coloured letter.
                  min(image.size.width, image.size.height) >= 32 else { continue }
            let tile = onWhite(image)
            try? tile.pngData()?.write(to: file, options: .atomic)
            return tile
        }
        // Offline says nothing about the site.
        if home != nil { try? Data().write(to: file) }
        return nil
    }

    /// See-through icons are drawn for a white page.
    private static func onWhite(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: image.size))
            image.draw(at: .zero)
        }
    }
}

enum FeedIconLinks {
    /// Icons a page advertises, sharpest first.
    static func links(in html: String, base: URL) -> [URL] {
        var found: [(url: URL, size: Int)] = []
        for tag in HTMLText.tags("link", in: html) {
            let rel = (HTMLText.attribute("rel", in: tag) ?? "").lowercased().split(separator: " ")
            let isTouch = rel.contains { $0.hasPrefix("apple-touch-icon") }
            guard isTouch || rel.contains("icon"), let href = HTMLText.attribute("href", in: tag),
                  let url = HTMLText.resolve(href, base: base).flatMap({ URL(string: $0) }),
                  url.pathExtension.lowercased() != "svg" else { continue }
            let size = HTMLText.attribute("sizes", in: tag)?.lowercased().split(separator: "x").first.flatMap { Int($0) }
            found.append((url, size ?? (isTouch ? 180 : 16)))
        }
        return found.sorted { $0.size > $1.size }.map(\.url)
    }
}
