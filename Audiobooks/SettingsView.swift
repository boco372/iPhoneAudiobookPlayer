import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var player: PlayerManager
    @Environment(\.dismiss) private var dismiss

    private let shortOptions = [10, 15, 30, 45, 60, 120, 300]
    private let longOptions = [300, 600, 900, 1200, 1800, 3600]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Short skip", selection: $player.shortSkipSeconds) {
                        ForEach(choices(shortOptions, including: player.shortSkipSeconds), id: \.self) {
                            Text(skipLabel($0)).tag($0)
                        }
                    }
                    Picker("Long skip", selection: $player.longSkipSeconds) {
                        ForEach(choices(longOptions, including: player.longSkipSeconds), id: \.self) {
                            Text(skipLabel($0)).tag($0)
                        }
                    }
                } header: {
                    Text("Skip buttons")
                } footer: {
                    Text("The short skip is also used by the lock screen and Control Center skip buttons.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// The preset list, plus the current value if it isn't one of the presets.
    private func choices(_ presets: [Int], including current: Int) -> [Int] {
        Array(Set(presets + [current])).sorted()
    }
}

/// "30 sec", "1 min", "1 min 30 sec"
func skipLabel(_ seconds: Int) -> String {
    if seconds < 60 { return "\(seconds) sec" }
    if seconds % 60 == 0 { return "\(seconds / 60) min" }
    return "\(seconds / 60) min \(seconds % 60) sec"
}

/// SF Symbols only has numbered skip icons for some values; otherwise use the plain one.
func skipIcon(forward: Bool, seconds: Int) -> String {
    let base = forward ? "goforward" : "gobackward"
    let numbered: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]
    return numbered.contains(seconds) ? "\(base).\(seconds)" : base
}
