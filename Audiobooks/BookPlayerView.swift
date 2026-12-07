import SwiftUI

struct BookPlayerView: View {
    let book: Book
    @EnvironmentObject var player: PlayerManager

    @State private var scrubbing = false
    @State private var scrubValue = 0.0
    @State private var opened = false

    /// The book the player is on. It can move on to the next folder by itself.
    private var shown: Book { player.book ?? book }

    private let sleepOptions = [1, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180]

    var body: some View {
        List {
            Section {
                nowPlayingHeader
                scrubber
                transportControls
                chapterButtons
                Toggle(isOn: $player.quietMode) {
                    Label("Quiet mode (20% volume)", systemImage: player.quietMode ? "speaker.wave.1.fill" : "speaker.wave.3.fill")
                }
            }

            Section("Sleep Timer") {
                Toggle("Sleep timer", isOn: $player.sleepEnabled)
                if player.sleepEnabled {
                    Picker("Sleep after", selection: $player.sleepMinutes) {
                        ForEach(sleepOptions, id: \.self) { Text("\($0) min").tag($0) }
                    }
                    HStack {
                        Text("Time left")
                        Spacer()
                        Text(formatTime(player.sleepRemaining)).monospacedDigit()
                    }
                    Text("Shake the phone while playing to restart the countdown. When time runs out, playback pauses; press play to start another sleep period.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Chapters") {
                ForEach(Array(shown.chapters.enumerated()), id: \.element.id) { index, chapter in
                    Button {
                        player.playChapter(index)
                    } label: {
                        HStack {
                            Text(chapter.title)
                            Spacer()
                            if isCurrent(index) {
                                Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
        .navigationTitle(shown.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Only open the book you tapped the first time; later the player may have moved on.
            guard !opened else { return }
            opened = true
            if player.book?.id != book.id { player.open(book) }
        }
    }

    private func isCurrent(_ index: Int) -> Bool {
        player.book != nil && player.chapterIndex == index
    }

    // MARK: Pieces

    private var nowPlayingHeader: some View {
        VStack(spacing: 4) {
            Text(shown.series.map { "\(shown.author) · \($0)" } ?? shown.author)
                .font(.subheadline).foregroundStyle(.secondary)
            Text(currentChapterTitle).font(.headline).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var currentChapterTitle: String {
        guard shown.chapters.indices.contains(player.chapterIndex) else { return shown.title }
        return shown.chapters[player.chapterIndex].title
    }

    private var scrubber: some View {
        VStack {
            Slider(
                value: Binding(get: { scrubbing ? scrubValue : player.currentTime },
                               set: { scrubValue = $0 }),
                in: 0...max(player.duration, 1)
            ) { editing in
                if editing { scrubValue = player.currentTime }
                scrubbing = editing
                if !editing { player.seek(to: scrubValue) }
            }
            HStack {
                Text(formatTime(scrubbing ? scrubValue : player.currentTime))
                Spacer()
                Text("-" + formatTime(max(0, player.duration - (scrubbing ? scrubValue : player.currentTime))))
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private var transportControls: some View {
        HStack(spacing: 14) {
            skipButton(skipIcon(forward: false, seconds: player.longSkipSeconds),
                       skipLabel(player.longSkipSeconds)) { player.skip(by: -Double(player.longSkipSeconds)) }
            skipButton(skipIcon(forward: false, seconds: player.shortSkipSeconds),
                       skipLabel(player.shortSkipSeconds)) { player.skip(by: -Double(player.shortSkipSeconds)) }

            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 64))
            }

            skipButton(skipIcon(forward: true, seconds: player.shortSkipSeconds),
                       skipLabel(player.shortSkipSeconds)) { player.skip(by: Double(player.shortSkipSeconds)) }
            skipButton(skipIcon(forward: true, seconds: player.longSkipSeconds),
                       skipLabel(player.longSkipSeconds)) { player.skip(by: Double(player.longSkipSeconds)) }
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity)
    }

    private var chapterButtons: some View {
        HStack {
            Button { player.previousChapter() } label: {
                Label("Previous", systemImage: "backward.end.fill")
            }
            Spacer()
            Button { player.nextChapter() } label: {
                Label("Next", systemImage: "forward.end.fill").labelStyle(TrailingIconLabelStyle())
            }
        }
        .buttonStyle(.borderless)
        .font(.subheadline)
    }

    private func skipButton(_ icon: String, _ caption: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.title2)
                Text(caption).font(.caption2)
            }
            .frame(minWidth: 44)
        }
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack { configuration.title; configuration.icon }
    }
}
