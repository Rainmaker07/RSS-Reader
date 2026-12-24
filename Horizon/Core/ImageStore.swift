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
        folder = URL.cachesDirectory.appending(path: "Pictures")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        memory.totalCostLimit = 80_000_000
        let folder = folder
        Task.detached(priority: .background) { Self.removeOldFiles(in: folder) }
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
            let digest = SHA256.hash(data: Data(key.utf8))
            let file = folder.appending(path: digest.map { String(format: "%02x", $0) }.joined())
            if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
                // Decoded here, so scrolling doesn't have to.
                return image.preparingForDisplay() ?? image
            }
            var request = URLRequest(url: url)
            request.setValue("image/*,*/*;q=0.5", forHTTPHeaderField: "Accept")
            guard let (data, _) = try? await FeedClient.session.data(for: request), data.count < 30_000_000,
                  let image = Self.shrink(data, to: pixels) else { return nil }
            // JPEG would turn see-through parts black.
            let opaque: [CGImageAlphaInfo] = [.none, .noneSkipFirst, .noneSkipLast]
            let isOpaque = image.cgImage.map { opaque.contains($0.alphaInfo) } ?? true
            try? (isOpaque ? image.jpegData(compressionQuality: 0.85) : image.pngData())?.write(to: file)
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

    private static func shrink(_ data: Data, to pixels: Int) -> UIImage? {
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
