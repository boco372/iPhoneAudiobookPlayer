import AVFoundation
import Combine
import CoreMotion
import MediaPlayer
import UIKit

/// Plays chapters, handles skipping, lock-screen controls, the sleep timer
/// and shake-to-reset.
@MainActor
final class PlayerManager: ObservableObject {

    // MARK: - Published state

    @Published private(set) var book: Book?
    @Published private(set) var chapterIndex = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isPlaying = false

    /// Sleep timer on/off. Changing it restarts the countdown.
    @Published var sleepEnabled: Bool {
        didSet {
            UserDefaults.standard.set(sleepEnabled, forKey: "sleepEnabled")
            resetSleepTimer()
        }
    }
    /// Length of one sleep period. Changing it restarts the countdown.
    @Published var sleepMinutes: Int {
        didSet {
            UserDefaults.standard.set(sleepMinutes, forKey: "sleepMinutes")
            resetSleepTimer()
        }
    }
    @Published private(set) var sleepRemaining: Double

    /// Quiet mode plays at a reduced volume, for late at night.
    @Published var quietMode: Bool {
        didSet {
            UserDefaults.standard.set(quietMode, forKey: "quietMode")
            applyVolume()
        }
    }
    /// How loud quiet mode is, as a fraction of normal (0.2 = 20%).
    private let quietLevel: Float = 0.2

    private var baseVolume: Float { quietMode ? quietLevel : 1 }

    private func applyVolume() {
        // During the last seconds of a sleep period the fade-out is applied on top.
        if sleepEnabled && isPlaying && sleepRemaining < fadeSeconds {
            player.volume = baseVolume * Float(sleepRemaining / fadeSeconds)
        } else {
            player.volume = baseVolume
        }
    }

    /// Lengths of the two skip buttons, in seconds (changed in Settings).
    @Published var shortSkipSeconds: Int {
        didSet {
            UserDefaults.standard.set(shortSkipSeconds, forKey: "shortSkipSeconds")
            updateSkipIntervals()
        }
    }
    @Published var longSkipSeconds: Int {
        didSet { UserDefaults.standard.set(longSkipSeconds, forKey: "longSkipSeconds") }
    }

    // MARK: - Tunables

    /// Volume fades out over this many seconds before the timer ends.
    private let fadeSeconds: Double = 10
    /// How hard you have to shake (in g, gravity removed). Lower = more sensitive.
    private let shakeThreshold: Double = 1.5
    /// A soft "ding" plays this many seconds before the sleep timer ends.
    private let warningSeconds: Double = 60
    /// Rewind after a pause is  rewindFactor × √(seconds paused),  up to rewindMaxSeconds.
    /// (10 s pause ≈ 9 s back, 1 min ≈ 23 s, 5 min ≈ 52 s, 15 min ≈ 90 s, 27+ min = 2 min.)
    private let rewindFactor: Double = 3
    private let rewindMaxSeconds: Double = 120
    /// Pauses shorter than this don't rewind at all.
    private let rewindMinPause: Double = 5

    // MARK: - Private

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var ticker: Timer?
    private var tickCount = 0
    private var cancellables = Set<AnyCancellable>()

    private let motion = CMMotionManager()
    private var lastShake = Date.distantPast

    private var dingPlayer: AVAudioPlayer?
    private var warningPlayed = false
    private var skipNextPauseStamp = false

    // MARK: - Init

    init() {
        let defaults = UserDefaults.standard
        let minutes = defaults.object(forKey: "sleepMinutes") as? Int ?? 30
        sleepMinutes = minutes
        sleepEnabled = defaults.object(forKey: "sleepEnabled") as? Bool ?? true
        sleepRemaining = Double(minutes) * 60
        quietMode = defaults.object(forKey: "quietMode") as? Bool ?? false
        shortSkipSeconds = defaults.object(forKey: "shortSkipSeconds") as? Int ?? 60
        longSkipSeconds = defaults.object(forKey: "longSkipSeconds") as? Int ?? 600

        // Position updates twice a second.
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor [weak self] in self?.timeUpdated(seconds) }
        }

        // Keep isPlaying in sync with the real player (calls, headphones unplugged, etc.).
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.playbackStatusChanged(status) }
            .store(in: &cancellables)

        // Auto-advance to the next chapter.
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .AVPlayerItemDidPlayToEndTime) {
                self?.chapterEnded()
            }
        }

        // One-second heartbeat for the sleep timer and progress saving.
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }

        dingPlayer = Self.makeDingPlayer()
        setupRemoteCommands()
    }

    // MARK: - Opening books and chapters

    func open(_ book: Book) {
        saveProgress()
        // Switching books isn't a "pause", so it shouldn't cause a rewind later.
        if isPlaying { skipNextPauseStamp = true }
        player.pause()
        self.book = book

        let defaults = UserDefaults.standard
        let key = progressKey(for: book)
        defaults.set(key, forKey: "lastBookKey")
        let savedChapter = defaults.integer(forKey: "chapter." + key)
        let savedPosition = defaults.double(forKey: "pos." + key)
        let index = min(max(savedChapter, 0), book.chapters.count - 1)
        loadChapter(index, start: savedPosition, play: false)
    }

    /// The book that was open when the app last ran, if it is still in the library.
    func lastBook(in authors: [Author]) -> Book? {
        guard let key = UserDefaults.standard.string(forKey: "lastBookKey") else { return nil }
        return authors.flatMap(\.books).first { progressKey(for: $0) == key }
    }

    func loadChapter(_ index: Int, start: Double = 0, play shouldPlay: Bool) {
        guard let book, book.chapters.indices.contains(index) else { return }
        if !shouldPlay { player.pause() }

        chapterIndex = index
        currentTime = start
        duration = 0

        let item = AVPlayerItem(url: book.chapters[index].url)
        player.replaceCurrentItem(with: item)
        if start > 0 {
            player.seek(to: CMTime(seconds: start, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero)
        }

        Task { [weak self] in
            let d = (try? await item.asset.load(.duration).seconds) ?? 0
            guard let self, self.player.currentItem === item else { return }
            self.duration = d.isFinite ? d : 0
            self.updateNowPlaying()
        }

        if shouldPlay { play() }
        updateNowPlaying()
        saveProgress()
    }

    // MARK: - Transport

    func play() {
        guard book != nil else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        player.volume = baseVolume
        player.play()
    }

    func pause() {
        player.pause()
    }

    func togglePlayPause() {
        isPlaying ? pause() : userPlay()
    }

    /// Used whenever the person presses play (screen, headphones, lock screen).
    /// Starts a fresh sleep period, and rewinds a little if playback was paused for a while.
    func userPlay() {
        guard book != nil, !isPlaying else { return }
        let rewind = rewindAmount()
        clearPauseStamp()
        resetSleepTimer()
        if rewind > 0 {
            Task { [weak self] in
                await self?.skipAsync(-rewind)
                self?.play()
            }
        } else {
            play()
        }
    }

    /// Used when a chapter is chosen from the list: also counts as pressing play.
    func playChapter(_ index: Int) {
        clearPauseStamp()
        resetSleepTimer()
        loadChapter(index, play: true)
    }

    // MARK: - Rewind after a pause

    private func rewindAmount() -> Double {
        let defaults = UserDefaults.standard
        guard let book,
              defaults.string(forKey: "pausedKey") == progressKey(for: book),
              defaults.object(forKey: "pausedAt") != nil else { return 0 }
        let pausedFor = Date().timeIntervalSince1970 - defaults.double(forKey: "pausedAt")
        guard pausedFor >= rewindMinPause else { return 0 }
        return min(rewindMaxSeconds, rewindFactor * pausedFor.squareRoot())
    }

    /// Remember when and where playback stopped. Kept on disk so it also works after the app restarts.
    private func stampPause() {
        guard let book else { return }
        let defaults = UserDefaults.standard
        defaults.set(Date().timeIntervalSince1970, forKey: "pausedAt")
        defaults.set(progressKey(for: book), forKey: "pausedKey")
    }

    private func clearPauseStamp() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "pausedAt")
        defaults.removeObject(forKey: "pausedKey")
    }

    func nextChapter() {
        guard let book, chapterIndex + 1 < book.chapters.count else { return }
        loadChapter(chapterIndex + 1, play: isPlaying)
    }

    func previousChapter() {
        if currentTime > 3 || chapterIndex == 0 {
            seek(to: 0)
        } else {
            loadChapter(chapterIndex - 1, play: isPlaying)
        }
    }

    func seek(to seconds: Double) {
        let t = max(0, duration > 0 ? min(seconds, duration) : seconds)
        currentTime = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    /// Skip forward (positive) or back (negative), crossing chapter boundaries if needed.
    func skip(by seconds: Double) {
        Task { await skipAsync(seconds) }
    }

    private func skipAsync(_ seconds: Double) async {
        guard let book else { return }
        var index = chapterIndex
        var position = currentTime + seconds

        if seconds >= 0 {
            while true {
                let d = index == chapterIndex ? duration : await Self.duration(of: book.chapters[index].url)
                if d <= 0 { break }
                if position <= d { break }
                if index + 1 >= book.chapters.count { position = d; break }
                position -= d
                index += 1
            }
        } else {
            while position < 0 && index > 0 {
                index -= 1
                position += await Self.duration(of: book.chapters[index].url)
            }
            position = max(position, 0)
        }

        if index == chapterIndex {
            seek(to: position)
        } else {
            loadChapter(index, start: position, play: isPlaying)
        }
    }

    private static func duration(of url: URL) async -> Double {
        let seconds = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
        return seconds.isFinite ? seconds : 0
    }

    // MARK: - Player callbacks

    private func timeUpdated(_ seconds: Double) {
        guard seconds.isFinite else { return }
        currentTime = seconds
    }

    private func playbackStatusChanged(_ status: AVPlayer.TimeControlStatus) {
        let playing = status != .paused
        guard playing != isPlaying else { return }
        isPlaying = playing
        if playing {
            startShakeDetection()
            clearPauseStamp()
        } else {
            stopShakeDetection()
            saveProgress()
            if skipNextPauseStamp {
                skipNextPauseStamp = false
            } else {
                stampPause()
            }
        }
        updateNowPlaying()
    }

    private func chapterEnded() {
        guard let book else { return }
        if chapterIndex + 1 < book.chapters.count {
            loadChapter(chapterIndex + 1, play: true)
        } else {
            // Finished the whole book: next time start from the beginning.
            let key = progressKey(for: book)
            UserDefaults.standard.set(0, forKey: "chapter." + key)
            UserDefaults.standard.set(0.0, forKey: "pos." + key)
        }
    }

    // MARK: - Sleep timer

    private var sleepSeconds: Double { Double(sleepMinutes) * 60 }

    private func resetSleepTimer() {
        sleepRemaining = sleepSeconds
        warningPlayed = false
        player.volume = baseVolume
    }

    private func tick() {
        tickCount += 1
        if isPlaying && tickCount % 5 == 0 { saveProgress() }

        // The countdown only runs while audio is playing.
        guard sleepEnabled, isPlaying else { return }
        sleepRemaining = max(0, sleepRemaining - 1)
        player.volume = sleepRemaining < fadeSeconds ? baseVolume * Float(sleepRemaining / fadeSeconds) : baseVolume

        // A soft ding about a minute before the end (not for very short timers).
        if !warningPlayed, sleepSeconds > warningSeconds, sleepRemaining > 0, sleepRemaining <= warningSeconds {
            warningPlayed = true
            playDing()
        }

        if sleepRemaining <= 0 {
            player.pause()
            // Re-arm: pressing play starts a brand new sleep period.
            resetSleepTimer()
        }
    }

    private func playDing() {
        guard let dingPlayer else { return }
        dingPlayer.volume = baseVolume
        dingPlayer.currentTime = 0
        dingPlayer.play()
    }

    /// Builds a short bell-like tone in code, so no sound file is needed.
    private static func makeDingPlayer() -> AVAudioPlayer? {
        let sampleRate = 44100
        let count = sampleRate          // one second of sound
        var samples: [Int16] = []
        samples.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(sampleRate)
            let attack = min(1.0, t / 0.004)
            let envelope = exp(-5.0 * t) * attack
            let a = sin(2 * Double.pi * 880 * t)
            let b = sin(2 * Double.pi * 1320 * t)
            let c = sin(2 * Double.pi * 1760 * t)
            let tone = 0.6 * a + 0.25 * b + 0.15 * c
            let level = max(-1.0, min(1.0, tone * envelope))
            samples.append(Int16(level * 0.7 * Double(Int16.max)))
        }

        func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8)] }
        func le32(_ v: UInt32) -> [UInt8] {
            [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
        }

        var bytes: [UInt8] = []
        bytes += Array("RIFF".utf8)
        bytes += le32(UInt32(36 + count * 2))
        bytes += Array("WAVE".utf8)
        bytes += Array("fmt ".utf8)
        bytes += le32(16)
        bytes += le16(1)                              // PCM
        bytes += le16(1)                              // mono
        bytes += le32(UInt32(sampleRate))
        bytes += le32(UInt32(sampleRate * 2))
        bytes += le16(2)
        bytes += le16(16)
        bytes += Array("data".utf8)
        bytes += le32(UInt32(count * 2))
        for s in samples { bytes += le16(UInt16(bitPattern: s)) }

        let player = try? AVAudioPlayer(data: Data(bytes))
        player?.prepareToPlay()
        return player
    }

    // MARK: - Shake to reset

    private func startShakeDetection() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 0.05
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let a = data?.userAcceleration else { return }
            let magnitude = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            Task { @MainActor [weak self] in self?.handleMotion(magnitude) }
        }
    }

    private func stopShakeDetection() {
        motion.stopDeviceMotionUpdates()
    }

    private func handleMotion(_ magnitude: Double) {
        guard sleepEnabled, isPlaying, magnitude > shakeThreshold else { return }
        guard Date().timeIntervalSince(lastShake) > 2 else { return }
        lastShake = Date()
        resetSleepTimer()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    // MARK: - Saved progress

    private func progressKey(for book: Book) -> String { book.progressKey }

    private func saveProgress() {
        guard let book else { return }
        let key = progressKey(for: book)
        UserDefaults.standard.set(chapterIndex, forKey: "chapter." + key)
        UserDefaults.standard.set(currentTime, forKey: "pos." + key)
    }

    // MARK: - Lock screen / Control Center

    private func updateNowPlaying() {
        guard let book, book.chapters.indices.contains(chapterIndex) else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: book.chapters[chapterIndex].title,
            MPMediaItemPropertyArtist: book.author,
            MPMediaItemPropertyAlbumTitle: book.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func updateSkipIntervals() {
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: shortSkipSeconds)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: shortSkipSeconds)]
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.userPlay() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.togglePlayPause() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: shortSkipSeconds)]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                if let self { self.skip(by: Double(self.shortSkipSeconds)) }
            }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: shortSkipSeconds)]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                if let self { self.skip(by: -Double(self.shortSkipSeconds)) }
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            // Bluetooth "next" button: skip forward by the short skip amount.
            Task { @MainActor [weak self] in
                if let self { self.skip(by: Double(self.shortSkipSeconds)) }
            }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            // Bluetooth "previous" button: skip back by the short skip amount.
            Task { @MainActor [weak self] in
                if let self { self.skip(by: -Double(self.shortSkipSeconds)) }
            }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor [weak self] in self?.seek(to: position) }
            return .success
        }
    }
}
