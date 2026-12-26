import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Horizon in the share sheet of Brave and other browsers: follows the site being read.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        let content = UIHostingController(rootView: ShareView(address: { await Self.address(in: providers) }) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(content)
        content.view.frame = view.bounds
        content.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(content.view)
        content.didMove(toParent: self)
    }

    private static func address(in providers: [NSItemProvider]) async -> URL? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            let item = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier)
            if let url = item as? URL ?? (item as? Data).flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }),
               url.scheme?.hasPrefix("http") == true { return url }
        }
        // Some apps share the address as plain text.
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            guard let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
                  let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { continue }
            let match = finder.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
            if let url = match?.url, url.scheme?.hasPrefix("http") == true { return url }
        }
        return nil
    }
}

private struct ShareView: View {
    enum Step { case looking, found(FoundFeed), added(String), failed(String) }

    var address: () async -> URL?
    var close: () -> Void
    @State private var step = Step.looking

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                switch step {
                case .looking:
                    ProgressView()
                    Text("Looking for this site’s feed").foregroundStyle(.secondary)
                case .found(let found):
                    LetterMark(title: found.feed.title, url: found.url.absoluteString, size: 64)
                    VStack(spacing: 4) {
                        Text(found.feed.title).font(.title2.bold()).multilineTextAlignment(.center)
                        Text(found.url.host() ?? "").foregroundStyle(.secondary)
                    }
                    if let latest = found.feed.items.first {
                        Text("Latest: \(latest.title)").font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).lineLimit(3)
                    }
                    Button { add(found) } label: {
                        Text("Add to Horizon").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                case .added(let title):
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green)
                    Text("\(title) will be there when you open Horizon.").multilineTextAlignment(.center)
                case .failed(let message):
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.secondary)
                    Text(message).multilineTextAlignment(.center)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Horizon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark", action: close) }
            }
        }
        .task { await look() }
    }

    private func look() async {
        guard let url = await address() else {
            step = .failed("There’s no web address here to add.")
            return
        }
        do {
            step = .found(try await FeedClient.discover(url.absoluteString))
        } catch {
            step = .failed(error.localizedDescription)
        }
    }

    private func add(_ found: FoundFeed) {
        let feed = SharedFeed(title: found.feed.title, url: found.url.absoluteString, siteURL: found.feed.siteURL)
        guard SharedFeed.add(feed) else {
            step = .failed("Couldn’t pass this on to Horizon. Add the address in the app instead.")
            return
        }
        step = .added(found.feed.title)
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            close()
        }
    }
}
