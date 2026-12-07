import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerManager
    @State private var pickingFolder = false
    @State private var path: [Book] = []
    @State private var didResume = false
    @State private var showingSettings = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if library.authors.isEmpty {
                    emptyState
                } else {
                    bookList
                }
            }
            .navigationTitle("Audiobooks")
            .onReceive(library.$authors) { authors in
                // The player needs the list order to know which folder comes next.
                player.bookOrder = authors.flatMap { $0.groups }.flatMap { $0.books }
            }
            .onAppear {
                // On launch, jump straight back into the book you were listening to.
                guard !didResume else { return }
                didResume = true
                if let book = player.lastBook(in: library.authors) {
                    path = [book]
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Choose Folder…", systemImage: "folder") { pickingFolder = true }
                        Button("Rescan Folder", systemImage: "arrow.clockwise") { library.rescan() }
                        Button("Settings…", systemImage: "gearshape") { showingSettings = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .navigationDestination(for: Book.self) { book in
                BookPlayerView(book: book)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): library.setRoot(url)
                case .failure(let error): library.errorMessage = error.localizedDescription
                }
            }
            .alert("Something went wrong",
                   isPresented: Binding(get: { library.errorMessage != nil },
                                        set: { if !$0 { library.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(library.errorMessage ?? "")
            }
        }
    }

    private var bookList: some View {
        List {
            if let current = player.book {
                Section("Now Playing") {
                    NavigationLink(value: current) {
                        VStack(alignment: .leading) {
                            Text(current.title).font(.headline)
                            Text(current.author).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            ForEach(library.groups) { group in
                Section(group.title) {
                    ForEach(group.books) { book in
                        NavigationLink(value: book) {
                            VStack(alignment: .leading) {
                                Text(book.title)
                                Text("\(book.chapters.count) chapters")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(library.rootName == nil ? "No Audiobooks Yet" : "No Books Found",
                  systemImage: "books.vertical")
        } description: {
            Text(library.rootName == nil
                 ? "Choose the folder that contains your audiobooks. Inside it, use AuthorName / Book Title / chapter files."
                 : "Nothing found in “\(library.rootName ?? "")”. Pick the top-level folder that contains the author folders.")
        } actions: {
            Button("Choose Folder") { pickingFolder = true }
                .buttonStyle(.borderedProminent)
        }
    }
}
