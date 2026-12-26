import SwiftUI
import WebKit

struct SettingsView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("todayStyle") private var style = TodayStyle.pictures
    @AppStorage(FullText.settingKey) private var showsFull = true
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var export = OPMLDocument(text: "")
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Today") {
                    Picker("Layout", selection: $style) {
                        Text("Pictures").tag(TodayStyle.pictures)
                        Text("Compact").tag(TodayStyle.compact)
                    }
                }
                Section {
                    Toggle("Show full articles", isOn: $showsFull)
                    Button("Sign out of all sites", role: .destructive) { signOut() }
                } header: {
                    Text("Reading")
                } footer: {
                    Text("Opening a story loads its page from the publisher, which can set cookies and run its scripts. To read a subscription, tap the globe on a story and sign in.")
                }
                Section {
                    NavigationLink("Muted words") { MutedWordsView() }
                } footer: {
                    Text("Hide stories about things you’d rather not read. For notifications, touch and hold a feed in Feeds.")
                }
                Section {
                    Button("Import feeds", systemImage: "square.and.arrow.down") { isImporting = true }
                    Button("Export feeds", systemImage: "square.and.arrow.up") {
                        export = OPMLDocument(text: library.exportFeeds())
                        isExporting = true
                    }
                    .disabled(library.feeds.isEmpty)
                } header: {
                    Text("Feed list")
                } footer: {
                    Text("Uses OPML, which other RSS apps can read and write.")
                }
                Section {
                    LabeledContent("Version", value: version)
                } footer: {
                    Text("Horizon goes straight to the publishers, with no server in between. Your feeds and reading stay on this iPhone.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [OPMLDocument.type, .xml, .data]) { read($0) }
            .fileExporter(isPresented: $isExporting, document: export, contentType: OPMLDocument.type, defaultFilename: "Horizon feeds") { result in
                if case .failure(let error) = result { message = error.localizedDescription }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") {}
            }
        }
    }

    private func signOut() {
        Task {
            await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                          modifiedSince: .distantPast)
            message = "Signed out."
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] ?? "") (\(info?["CFBundleVersion"] ?? ""))"
    }

    private func read(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let entries = OPML.read(try Data(contentsOf: url)) else {
                message = "That file isn’t a feed list. Look for one ending in .opml."
                return
            }
            let count = library.importFeeds(entries)
            message = count == 0 ? "You already follow every feed in that list." : "Added \(count) feed\(count == 1 ? "" : "s")."
            Task { await library.refreshAll() }
        } catch {
            message = error.localizedDescription
        }
    }
}

struct MutedWordsView: View {
    @Environment(Library.self) private var library
    @State private var words = Mute.saved
    @State private var new = ""

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Word or phrase", text: $new).onSubmit(add).submitLabel(.done)
                    Button("Add", action: add).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text("Stories with one of these in the headline or opening lines disappear from your lists, notifications and the widget. Saved and Search still show them.")
            }
            if !words.isEmpty {
                Section("Muted") {
                    ForEach(words, id: \.self) { Text($0) }
                        .onDelete {
                            words.remove(atOffsets: $0)
                            library.setMuted(words)
                        }
                }
            }
        }
        .navigationTitle("Muted words")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !words.isEmpty { EditButton() } }
    }

    private func add() {
        let word = new.trimmingCharacters(in: .whitespacesAndNewlines)
        new = ""
        guard !word.isEmpty, !words.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) else { return }
        words.insert(word, at: 0)
        library.setMuted(words)
    }
}
