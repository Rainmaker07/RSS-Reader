import SwiftData
import SwiftUI

struct AddFeedView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var folder = ""
    @State private var found: FoundFeed?
    @State private var message: String?
    @State private var lookup: Task<Void, Never>?
    @FocusState private var isFocused: Bool

    private var isKnown: Bool { found.map { library.feed(at: $0.url.absoluteString) != nil } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("example.com", text: $address)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .focused($isFocused)
                            .onSubmit(find)
                            .accessibilityLabel("Website, feed or channel address")
                        if lookup != nil { ProgressView() }
                    }
                } header: {
                    Text("Website, feed or channel address")
                } footer: {
                    if let message { Text(message).foregroundStyle(.red) }
                }
                if let found {
                    Section {
                        HStack(spacing: 14) {
                            FeedMark(title: found.feed.title, url: found.url.absoluteString, size: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(found.feed.title).font(.headline)
                                Text(isKnown ? "Already in your feeds" : found.url.host() ?? "")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(Array(found.feed.items.prefix(3).enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline) {
                                Text(item.title).lineLimit(2)
                                Spacer()
                                if let date = item.published {
                                    Text(date, format: .dateTime.day().month()).foregroundStyle(.secondary)
                                }
                            }
                            .font(.subheadline)
                        }
                    }
                    if !isKnown { FolderSection(folder: $folder) }
                }
            }
            .navigationTitle("Add a feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let found {
                        Button("Add feed", systemImage: "checkmark") {
                            library.subscribe(to: found, folder: folder.trimmingCharacters(in: .whitespaces))
                            dismiss()
                        }
                        .disabled(isKnown)
                    } else {
                        Button("Find", systemImage: "magnifyingglass", action: find).disabled(address.isEmpty || lookup != nil)
                    }
                }
            }
            .onChange(of: address) {
                lookup?.cancel()
                lookup = nil
                found = nil
                message = nil
            }
            .onAppear { isFocused = true }
            .onDisappear { lookup?.cancel() }
        }
    }

    private func find() {
        guard !address.isEmpty else { return }
        lookup?.cancel()
        message = nil
        let input = address
        lookup = Task {
            do {
                let result = try await FeedClient.discover(input)
                guard !Task.isCancelled else { return }
                found = result
                isFocused = false
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
            lookup = nil
        }
    }
}

struct FolderSection: View {
    @Binding var folder: String
    @Query private var feeds: [Feed]

    var body: some View {
        let names = Set(feeds.map(\.folder)).filter { !$0.isEmpty }.sorted()
        Section("Folder") {
            TextField("No folder", text: $folder).accessibilityLabel("Folder name")
            ForEach(names, id: \.self) { name in
                Button { folder = name } label: {
                    HStack {
                        Label(name, systemImage: "folder")
                        Spacer()
                        if folder == name { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                }
                .accessibilityAddTraits(folder == name ? .isSelected : [])
            }
        }
    }
}

struct MoveFeedView: View {
    var feed: Feed
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""

    var body: some View {
        NavigationStack {
            Form { FolderSection(folder: $folder) }
                .navigationTitle(feed.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Move", systemImage: "checkmark") { library.move(feed, to: folder); dismiss() }
                    }
                }
                .onAppear { folder = feed.folder }
        }
        .presentationDetents([.medium, .large])
    }
}
