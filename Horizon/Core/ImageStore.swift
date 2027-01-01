import CryptoKit
import ImageIO
import UIKit

/// Downloads, shrinks and keeps story pictures so lists stay smooth and work offline.
actor ImageStore {
    static let shared = ImageStore()
    /// Safe to use from any thread, so lists can look here without waiting.
    nonisolated(unsafe) private let memory = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let folder: URL

    init() {
        folder = Self.directory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        memory.totalCostLimit = 80_000_000
        let folder = folder
        Task.detached(priority: .background) { Self.removeOldFiles(in: folder) }
    }

    static let directory = URL.cachesDirectory.appending(path: "Pictures")

    /// The name of the file a list has already stored this picture in, if it has.
    nonisolated static func storedName(_ url: URL, pixels: Int) -> String? {
        let file = name(url, pixels).fileName
        return FileManager.default.fileExists(atPath: directory.appending(path: file).path) ? file : nil
    }

    /// A picture that is ready to draw right now.
    nonisolated func ready(_ url: URL, pixels: Int) -> UIImage? {
        memory.object(forKey: Self.name(url, pixels) as NSString)
    }

    private static func name(_ url: URL, _ pixels: Int) -> String { "\(pixels)|\(url.absoluteString)" }

    func image(for url: URL, pixels: Int) async -> UIImage? {
        let key = Self.name(url, pixels)
        if let hit = memory.object(forKey: key as NSString) { return hit }
        if let task = inFlight[key] { return await task.value }
        let folder = folder
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            let file = folder.appending(path: key.fileName)
            if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
                // Decoded here, so scrolling doesn't have to.
                return image.preparingForDisplay() ?? image
            }
            var data = SavedPictures.data(for: url.absoluteString)
            if data == nil { data = await Self.download(url) }
            guard let data, let image = Self.shrink(data, to: pixels) else { return nil }
            try? Self.encode(image)?.write(to: file)
            return image
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image {
            memory.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * 4))
        }
        return image
    }

    /// Stories move on, so pictures are only kept for a month.
    private static func removeOldFiles(in folder: URL) {
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        for file in files ?? [] {
            guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  date < .now.addingTimeInterval(-30 * 86_400) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func download(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.setValue("image/*,*/*;q=0.5", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await FeedClient.session.data(for: request), data.count < 30_000_000,
              (response as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true else { return nil }
        return data
    }

    static func encode(_ image: UIImage) -> Data? {
        // JPEG would turn see-through parts black.
        let opaque: [CGImageAlphaInfo] = [.none, .noneSkipFirst, .noneSkipLast]
        let isOpaque = image.cgImage.map { opaque.contains($0.alphaInfo) } ?? true
        return isOpaque ? image.jpegData(compressionQuality: 0.85) : image.pngData()
    }

    static func shrink(_ data: Data, to pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: pixels,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

extension String {
    /// A file name that stands for this text.
    var fileName: String { SHA256.hash(data: Data(utf8)).map { String(format: "%02x", $0) }.joined() }
}
