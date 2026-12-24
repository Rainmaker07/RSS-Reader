import SwiftUI

extension Color {
    /// RSS orange. Used only for unread dots, sliders and switches.
    static let signal = Color(red: 0.95, green: 0.42, blue: 0.11)
}

struct ReaderRoute: Hashable {
    /// The list as it stood when the story was opened, so Next keeps working
    /// even after stories drop out of an unread list.
    var uids: [String]
    var index: Int
}

/// Letter tile for a feed. Colours are derived from the address, so no favicon service is contacted.
struct FeedMark: View {
    var title: String
    var url: String
    var size: CGFloat = 30

    private static let palette: [Color] = [
        Color(red: 0.14, green: 0.29, blue: 0.40), Color(red: 0.24, green: 0.48, blue: 0.44),
        Color(red: 0.70, green: 0.23, blue: 0.28), Color(red: 0.29, green: 0.31, blue: 0.61),
        Color(red: 0.54, green: 0.35, blue: 0.00), Color(red: 0.12, green: 0.44, blue: 0.70),
        Color(red: 0.36, green: 0.38, blue: 0.43), Color(red: 0.48, green: 0.25, blue: 0.50),
    ]

    var body: some View {
        let hash = url.unicodeScalars.reduce(UInt32(2_166_136_261)) { ($0 ^ $1.value) &* 16_777_619 }
        let seed = (hash ^ (hash >> 15)) >> 4
        Text(title.first.map { String($0).uppercased() } ?? "•")
            .font(.system(size: size * 0.56, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Self.palette[Int(seed % UInt32(Self.palette.count))], in: .rect(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct StoryImage: View {
    var url: URL
    var pixels: Int
    @State private var image: UIImage?
    @State private var shown: URL?

    var body: some View {
        // Pictures seen before appear with the row, without a grey flash.
        let picture = shown == url ? image : ImageStore.shared.ready(url, pixels: pixels)
        Color(.secondarySystemFill)
            .overlay {
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFill().transition(.opacity)
                }
            }
            .clipped()
            .task(id: url) {
                // Coming back to a list runs this again; the picture is already here.
                guard shown != url else { return }
                let isReady = ImageStore.shared.ready(url, pixels: pixels) != nil
                let loaded = await ImageStore.shared.image(for: url, pixels: pixels)
                // The row may have moved on to another story while this was loading.
                guard !Task.isCancelled, let loaded else { return }
                withAnimation(isReady ? nil : .easeOut(duration: 0.2)) {
                    image = loaded
                    shown = url
                }
            }
            .accessibilityHidden(true)
    }
}

struct SourceLine: View {
    var article: Article
    var showsMark = true
    var showsMinutes = false

    var body: some View {
        HStack(spacing: 6) {
            if showsMark { FeedMark(title: article.feedTitle, url: article.feedURL, size: 18) }
            Text(article.feedTitle).lineLimit(1)
            Spacer(minLength: 8)
            if article.isSaved { Image(systemName: "bookmark.fill").imageScale(.small).accessibilityLabel("Saved") }
            Group {
                if showsMinutes {
                    Text("\(article.minutes) min read")
                } else {
                    Text(article.published, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                }
            }
            .lineLimit(1)
            if !article.isRead {
                Circle().fill(Color.signal).frame(width: 8, height: 8).accessibilityLabel("Unread")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

struct LargeStory: View {
    var article: Article

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let url = article.imageURL {
                StoryImage(url: url, pixels: 1200)
                    .aspectRatio(1.55, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 26, style: .continuous))
            }
            SourceLine(article: article, showsMinutes: article.words > 150)
            Text(article.title)
                .font(.system(.title2, design: .serif, weight: .semibold))
                .foregroundStyle(article.isRead ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

struct StoryRow: View {
    var article: Article

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                SourceLine(article: article)
                Text(article.title)
                    .font(.headline)
                    .foregroundStyle(article.isRead ? .secondary : .primary)
                    .lineLimit(4)
            }
            if let url = article.imageURL {
                StoryImage(url: url, pixels: 400)
                    .frame(width: 72, height: 72)
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct CompactRow: View {
    var article: Article

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            FeedMark(title: article.feedTitle, url: article.feedURL)
            VStack(alignment: .leading, spacing: 2) {
                SourceLine(article: article, showsMark: false)
                Text(article.title)
                    .font(.body.weight(article.isRead ? .regular : .semibold))
                    .foregroundStyle(article.isRead ? .secondary : .primary)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Link, swipe and long-press behaviour shared by every story list.
struct StoryLink<Label: View>: View {
    @Environment(Library.self) private var library
    var article: Article
    var route: ReaderRoute
    @ViewBuilder var label: Label

    var body: some View {
        NavigationLink(value: route) { label }
            .navigationLinkIndicatorVisibility(.hidden)
            .swipeActions(edge: .leading) { readButton.tint(.signal) }
            .swipeActions(edge: .trailing) { saveButton.tint(.indigo) }
            .contextMenu {
                readButton
                saveButton
                if let url = article.linkURL { ShareLink(item: url) }
            }
    }

    private var readButton: some View {
        Button(article.isRead ? "Mark as unread" : "Mark as read",
               systemImage: article.isRead ? "circle.fill" : "checkmark") {
            library.markRead([article], !article.isRead)
        }
    }

    private var saveButton: some View {
        Button(article.isSaved ? "Remove from Saved" : "Save",
               systemImage: article.isSaved ? "bookmark.slash" : "bookmark") {
            library.toggleSaved(article)
        }
    }
}
