import UIKit
import WebKit

/// Pictures of saved stories. Unlike the ones in ImageStore, these stay until the story is unsaved.
enum SavedPictures {
    static let scheme = "horizon-picture"

    private static let folder: URL = {
        var folder = URL.applicationSupportDirectory.appending(path: "Saved pictures")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // They can be downloaded again, so they needn't fill up backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        return folder
    }()

    private static func file(_ name: String) -> URL { folder.appending(path: name) }

    /// The address that shows the stored copy, if there is one.
    static func stored(_ address: String) -> String? {
        let name = address.fileName
        return FileManager.default.fileExists(atPath: file(name).path) ? "\(scheme)://saved/\(name)" : nil
    }

    static func data(for address: String) -> Data? { try? Data(contentsOf: file(address.fileName)) }

    static func keep(_ addresses: [String]) async {
        for address in addresses where stored(address) == nil {
            guard let url = URL(string: address) else { continue }
            let file = Self.file(address.fileName)
            await Task.detached(priority: .utility) {
                guard let data = await ImageStore.download(url), let image = ImageStore.shrink(data, to: 1400) else { return }
                try? ImageStore.encode(image)?.write(to: file, options: .atomic)
            }.value
        }
    }

    static func remove(_ addresses: [String]) {
        for address in addresses { try? FileManager.default.removeItem(at: file(address.fileName)) }
    }

    /// Hands stored pictures to the reader's web view.
    final class Handler: NSObject, WKURLSchemeHandler {
        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            guard let url = task.request.url, let data = try? Data(contentsOf: Self.file(for: url)) else {
                return task.didFailWithError(URLError(.fileDoesNotExist))
            }
            let type = data.first == 0x89 ? "image/png" : "image/jpeg"
            task.didReceive(URLResponse(url: url, mimeType: type, expectedContentLength: data.count, textEncodingName: nil))
            task.didReceive(data)
            task.didFinish()
        }

        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

        private static func file(for url: URL) -> URL {
            url.host() == "cache" ? ImageStore.directory.appending(path: url.lastPathComponent) : SavedPictures.file(url.lastPathComponent)
        }
    }
}
