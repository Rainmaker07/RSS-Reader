import CryptoKit
import ImageIO
import UIKit

/// Downloads, shrinks and keeps story pictures so lists stay smooth and work offline.
actor ImageStore {
    static let shared = ImageStore()
    private let memory = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let folder: URL

    init() {
        folder = URL.cachesDirectory.appending(path: "Pictures")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        memory.totalCostLimit = 80_000_000
    }

    func image(for url: URL, pixels: Int) async -> UIImage? {
        let digest = SHA256.hash(data: Data("\(pixels)|\(url.absoluteString)".utf8))
        let key = digest.map { String(format: "%02x", $0) }.joined()
        if let hit = memory.object(forKey: key as NSString) { return hit }
        if let task = inFlight[key] { return await task.value }
        let file = folder.appending(path: key)
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
                // Decoded here, so scrolling doesn't have to.
                return image.preparingForDisplay() ?? image
            }
            guard let (data, _) = try? await FeedClient.session.data(from: url), data.count < 30_000_000,
                  let image = Self.shrink(data, to: pixels) else { return nil }
            try? image.jpegData(compressionQuality: 0.85)?.write(to: file)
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

    private static func shrink(_ data: Data, to pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: pixels,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
