import Foundation

struct Chapter: Identifiable, Hashable {
    let url: URL
    var id: URL { url }
    var title: String { url.deletingPathExtension().lastPathComponent }
}

struct Book: Identifiable, Hashable {
    let url: URL
    let author: String
    let series: String?      // nil when the book sits directly under the author
    let title: String
    let chapters: [Chapter]
    var id: URL { url }

    /// Used to save your place. Books without a series keep the same key as before.
    var progressKey: String { [author, series, title].compactMap { $0 }.joined(separator: "/") }
}

/// A heading in the book list: an author's stand-alone books, or one of their series.
struct BookGroup: Identifiable {
    let id: String
    let title: String
    let books: [Book]
}

struct Author: Identifiable {
    let name: String
    let books: [Book]
    var id: String { name }

    var groups: [BookGroup] {
        var result: [BookGroup] = []
        let standalone = books.filter { $0.series == nil }
        if !standalone.isEmpty {
            result.append(BookGroup(id: name, title: name, books: standalone))
        }
        let seriesNames = Set(books.compactMap { $0.series })
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for series in seriesNames {
            result.append(BookGroup(id: name + "/" + series,
                                    title: "\(name) · \(series)",
                                    books: books.filter { $0.series == series }))
        }
        return result
    }
}

/// "1:05:09" or "5:09"
func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%d:%02d", m, s)
}
