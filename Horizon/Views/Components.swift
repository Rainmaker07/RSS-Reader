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

    /// Every row carries the list, so hashing all of it would be slow.
    func hash(into hasher: inout Hasher) {
        hasher.combine(index)
        hasher.combine(uids.count)
    }
}

/// The site's own icon, or a coloured letter until there is one.
struct FeedMark: View {
    var title: String
    var url: String
    var size: CGFloat = 30

    var body: some View {
        if let icon = FeedIcons.shared.image(for: url) {
            let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            Image(uiImage: icon).resizable().scaledToFill()
                .frame(width: size, height: size)
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5) }
                .accessibilityHidden(true)
        } else {
            LetterMark(title: title, url: url, size: size)
        }
    }
}

struct StoryImage: View {
    var url: URL
    var pixels: Int
    /// Lets the row close up when there is no picture to show.
    var onFail: () -> Void = {}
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
                guard !Task.isCancelled else { return }
                guard let loaded else { return onFail() }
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
                if showsMinutes, let minutes = article.minutes {
                    Text("\(minutes) min read")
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
    @Environment(Library.self) private var library
    /// The round of pictures in which this one failed.
    @State private var brokenRound: Int?
    private var isBroken: Bool { brokenRound == library.pictureRound }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let url = article.imageURL, !isBroken {
                StoryImage(url: url, pixels: 1200) { brokenRound = library.pictureRound }
                    .aspectRatio(1.55, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 26, style: .continuous))
            }
            SourceLine(article: article, showsMinutes: true)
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
    @Environment(Library.self) private var library
    /// The round of pictures in which this one failed.
    @State private var brokenRound: Int?
    private var isBroken: Bool { brokenRound == library.pictureRound }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                SourceLine(article: article)
                Text(article.title)
                    .font(.headline)
                    .foregroundStyle(article.isRead ? .secondary : .primary)
                    .lineLimit(4)
            }
            if let url = article.imageURL, !isBroken {
                StoryImage(url: url, pixels: 400) { brokenRound = library.pictureRound }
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

/// A story in a row that scrolls sideways.
struct StoryCard: View {
    var article: Article
    @Environment(Library.self) private var library
    /// The round of pictures in which this one failed.
    @State private var brokenRound: Int?
    private var isBroken: Bool { brokenRound == library.pictureRound }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let url = article.imageURL, !isBroken {
                    StoryImage(url: url, pixels: 700) { brokenRound = library.pictureRound }
                } else {
                    Color(.secondarySystemFill)
                        .overlay { FeedMark(title: article.feedTitle, url: article.feedURL, size: 52) }
                }
            }
            .frame(height: 132)
            .clipShape(.rect(cornerRadius: 20, style: .continuous))
            SourceLine(article: article, showsMinutes: true)
            Text(article.title)
                .font(.system(.headline, design: .serif))
                .foregroundStyle(article.isRead ? .secondary : .primary)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .frame(width: 216)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Link, swipe and long-press behaviour shared by every story list.
struct StoryLink<Label: View>: View {
    var article: Article
    var route: ReaderRoute
    @ViewBuilder var label: Label

    var body: some View {
        NavigationLink(value: route) { label }
            .navigationLinkIndicatorVisibility(.hidden)
            .swipeActions(edge: .leading) { ReadButton(article: article).tint(.signal) }
            .swipeActions(edge: .trailing) { SaveButton(article: article).tint(.indigo) }
            .storyMenu(article)
    }
}

extension View {
    func storyMenu(_ article: Article) -> some View {
        contextMenu {
            ReadButton(article: article)
            SaveButton(article: article)
            if let url = article.linkURL { ShareLink(item: url) }
        }
    }

    /// On iOS 26 a safe area bar fades out the large title above it.
    @ViewBuilder
    func topBar(@ViewBuilder _ bar: @escaping () -> some View) -> some View {
        if #available(iOS 27, *) {
            safeAreaBar(edge: .top, content: bar)
        } else {
            safeAreaInset(edge: .top, spacing: 0) { bar().frame(maxWidth: .infinity).background(.bar) }
                .scrollEdgeEffectStyle(.hard, for: .top)
        }
    }
}

struct ReadButton: View {
    @Environment(Library.self) private var library
    var article: Article

    var body: some View {
        Button(article.isRead ? "Mark as unread" : "Mark as read",
               systemImage: article.isRead ? "circle.fill" : "checkmark") {
            library.markRead([article], !article.isRead)
        }
    }
}

struct SaveButton: View {
    @Environment(Library.self) private var library
    var article: Article

    var body: some View {
        Button(article.isSaved ? "Remove from Saved" : "Save",
               systemImage: article.isSaved ? "bookmark.fill" : "bookmark") {
            library.toggleSaved(article)
        }
    }
}

/// The plain list used for feeds, saved stories and search.
struct StoryList<Empty: View>: View {
    var stories: [Article]
    @ViewBuilder var empty: Empty

    var body: some View {
        let uids = stories.map(\.uid)
        List(Array(stories.enumerated()), id: \.element.uid) { index, article in
            StoryLink(article: article, route: .init(uids: uids, index: index)) { StoryRow(article: article) }
        }
        .listStyle(.plain)
        .overlay { if stories.isEmpty { empty } }
    }
}
