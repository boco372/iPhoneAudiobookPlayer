import SwiftUI

@main
struct AudiobooksApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var player = PlayerManager()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .environmentObject(player)
        }
    }
}
