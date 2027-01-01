import SwiftUI
import WidgetKit

@main
struct HorizonWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Stories", provider: Provider()) { entry in
            StoriesView(content: entry.content)
        }
        .configurationDisplayName("Top stories")
        .description("The newest stories from your feeds.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

struct Entry: TimelineEntry {
    var date = Date.now
    var content: WidgetContent?

    static let sample = Entry(content: WidgetContent(stories: [
        .init(id: "1", title: "A new map of the oldest light", feedTitle: "Space", feedURL: "a", picture: nil),
        .init(id: "2", title: "What the ruins were trying to say", feedTitle: "History", feedURL: "b", picture: nil),
        .init(id: "3", title: "The quiet art of the long essay", feedTitle: "Essays", feedURL: "c", picture: nil),
    ]))
}

/// Horizon asks for a new look whenever stories change, so one entry is enough.
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? .sample : Entry(content: SharedStore.read(WidgetContent.self, .widget)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = Entry(content: SharedStore.read(WidgetContent.self, .widget))
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct StoriesView: View {
    var content: WidgetContent?
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let stories = content?.stories ?? []
        Group {
            if let first = stories.first {
                switch family {
                case .systemSmall: LeadStory(story: first).widgetURL(StoryAddress.url(uid: first.id))
                case .accessoryRectangular: lockScreen(first)
                case .systemLarge:
                    VStack(spacing: 0) {
                        Link(destination: StoryAddress.url(uid: first.id)) { LeadStory(story: first) }
                        rows(Array(stories.dropFirst().prefix(3))).padding(16)
                    }
                default:
                    HStack(spacing: 0) {
                        Link(destination: StoryAddress.url(uid: first.id)) { LeadStory(story: first) }
                        rows(Array(stories.dropFirst().prefix(2))).padding(14)
                    }
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "sun.horizon").font(.title2)
                    Text(content == nil ? "Open Horizon to see your stories here." : "You’re all caught up")
                        .font(.footnote).multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
                .padding()
            }
        }
        .containerBackground(.background, for: .widget)
    }

    private func lockScreen(_ story: WidgetContent.Story) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(story.feedTitle).font(.caption2.weight(.semibold)).lineLimit(1).widgetAccentable()
            Text(story.title).font(.headline).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(StoryAddress.url(uid: story.id))
    }

    private func rows(_ stories: [WidgetContent.Story]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(stories) { story in
                Link(destination: StoryAddress.url(uid: story.id)) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            SiteMark(story: story, size: 14)
                            Text(story.feedTitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Text(story.title).font(.footnote.weight(.semibold)).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// The site's own icon, or its letter.
private struct SiteMark: View {
    var story: WidgetContent.Story
    var size: CGFloat

    var body: some View {
        if let icon = story.icon.flatMap(UIImage.init(data:)) {
            Image(uiImage: icon).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.28, style: .continuous))
        } else {
            LetterMark(title: story.feedTitle, url: story.feedURL, size: size)
        }
    }
}

private struct LeadStory: View {
    var story: WidgetContent.Story

    var body: some View {
        let picture = story.picture.flatMap(UIImage.init(data:))
        VStack(alignment: .leading, spacing: 3) {
            if picture == nil { SiteMark(story: story, size: 28) }
            Spacer(minLength: 0)
            Text(story.feedTitle).font(.caption2.weight(.semibold)).lineLimit(1).opacity(0.85)
            Text(story.title).font(.system(.subheadline, design: .serif, weight: .semibold)).lineLimit(4)
        }
        .foregroundStyle(picture == nil ? Color.primary : .white)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background {
            if let picture {
                Color.clear
                    .overlay { Image(uiImage: picture).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill() }
                    .overlay { LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom) }
                    .clipped()
            }
        }
        .accessibilityElement(children: .combine)
    }
}
