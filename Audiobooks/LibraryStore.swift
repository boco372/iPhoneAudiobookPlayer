import Combine
import Foundation

/// Remembers the root folder you picked (via a security-scoped bookmark) and
/// scans it for  Author / [Series /] Book Title / chapter files.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var authors: [Author] = []
    @Published private(set) var rootName: String?
    @Published var errorMessage: String?

    private let bookmarkKey = "rootFolderBookmark"
    private let audioExtensions: Set<String> = ["mp3", "m4a", "m4b"]
    private(set) var rootURL: URL?

    /// Every heading shown in the list (stand-alone books and series, per author).
    var groups: [BookGroup] { authors.flatMap { $0.groups } }

    init() {
        restoreRoot()
    }

    // MARK: Choosing the folder

    func setRoot(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            errorMessage = "iOS did not give this app access to that folder."
            return
        }
        saveBookmark(for: url)
        rootURL?.stopAccessingSecurityScopedResource()
        rootURL = url   // keep access open while the app runs, so playback can read files
        rescan()
    }

    private func saveBookmark(for url: URL) {
        do {
            let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        } catch {
            errorMessage = "Could not remember the folder: \(error.localizedDescription)"
        }
    }

    private func restoreRoot() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else {
            errorMessage = "Could not reopen your audiobook folder. Please choose it again."
            return
        }
        if stale { saveBookmark(for: url) }
        rootURL = url
        rescan()
    }

    // MARK: Scanning

    func rescan() {
        guard let root = rootURL else { return }
        rootName = root.lastPathComponent

        var result: [Author] = []
        for authorURL in subfolders(of: root) {
            let authorName = authorURL.lastPathComponent
            var books: [Book] = []
            collectBooks(in: authorURL, author: authorName, path: [], into: &books)
            books.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            if !books.isEmpty {
                result.append(Author(name: authorName, books: books))
            }
        }
        result.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        authors = result
    }

    /// Any folder below an author that directly contains audio files is a book.
    /// Folders between the author and the book (one or more) form the series name.
    /// `path` holds the folder names below the author, e.g. ["Series", "Book"].
    private func collectBooks(in folder: URL, author: String, path: [String], into books: inout [Book]) {
        if let title = path.last {
            let files = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            let chapters = files
                .filter { audioExtensions.contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                .map { Chapter(url: $0) }
            if !chapters.isEmpty {
                let series = path.count > 1 ? path.dropLast().joined(separator: " / ") : nil
                books.append(Book(url: folder, author: author, series: series, title: title, chapters: chapters))
            }
        }
        for sub in subfolders(of: folder) {
            collectBooks(in: sub, author: author, path: path + [sub.lastPathComponent], into: &books)
        }
    }

    private func subfolders(of url: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }
}
