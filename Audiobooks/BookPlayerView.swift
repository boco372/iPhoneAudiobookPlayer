import SwiftUI

struct BookPlayerView: View {
    let book: Book
    @EnvironmentObject var player: PlayerManager

    @State private var scrubbing = false
    @State private var scrubValue = 0.0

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
                ForEach(Array(book.chapters.enumerated()), id: \.element.id) { index, chapter in
                    Button {
                        player.loadChapter(index, play: true)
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
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if player.book?.id != book.id { player.open(book) }
        }
    }

    private func isCurrent(_ index: Int) -> Bool {
        player.book?.id == book.id && player.chapterIndex == index
    }

    // MARK: Pieces

    private var nowPlayingHeader: some View {
        VStack(spacing: 4) {
            Text(book.series.map { "\(book.author) · \($0)" } ?? book.author)
                .font(.subheadline).foregroundStyle(.secondary)
            Text(currentChapterTitle).font(.headline).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var currentChapterTitle: String {
        guard player.book?.id == book.id, book.chapters.indices.contains(player.chapterIndex) else { return book.title }
        return book.chapters[player.chapterIndex].title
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
