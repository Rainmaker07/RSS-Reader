import SwiftUI

struct SettingsView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("todayStyle") private var style = TodayStyle.pictures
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
                    Text("Horizon talks only to the sites you follow. Your feeds and reading stay on this iPhone.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [OPMLDocument.type, .xml, .data]) { read($0) }
            .fileExporter(isPresented: $isExporting, document: export, contentType: .xml, defaultFilename: "Horizon feeds.opml") { result in
                if case .failure(let error) = result { message = error.localizedDescription }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") {}
            }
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
