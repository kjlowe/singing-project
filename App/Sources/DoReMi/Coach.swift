import AppKit
import AVFoundation
import OSLog
import SingCore
import UniformTypeIdentifiers

/// What the microphone hears right now. Written by the pitch queue and read by the screen.
final class Listener: @unchecked Sendable {
    struct Now { var midi: Double?, level = -120.0, time = 0.0 }

    private let lock = NSLock()
    private var now = Now()
    private var singing: Performance?

    var latest: Now { lock.withLock { now } }
    var performance: Performance? {
        get { lock.withLock { singing } }
        set { lock.withLock { singing = newValue } }
    }

    func hear(_ reading: PitchDetector.Reading, at time: Double) {
        lock.withLock { now = Now(midi: reading.midi, level: reading.level, time: time) }
        performance?.hear(reading.midi, at: time)
    }
}

/// Runs the app: which song, playing or stopped, the microphone and the settings.
@MainActor
final class Coach: ObservableObject {
    enum State { case stopped, preparing, playing }

    @Published private(set) var songs = Exercises.all
    @Published var songIndex = 0 { didSet { if songIndex != oldValue { startAgain() } } }
    @Published private(set) var state = State.stopped
    /// The last thing sung, kept on screen after the music stops.
    @Published private(set) var performance: Performance?
    /// The place to show while stopped.
    @Published var lookBackBeat = 0.0

    /// The part with the most misses the last time the whole song was sung.
    struct Tricky { let part: TrickyPart, score: Score, name: String }
    @Published private(set) var tricky: Tricky?
    /// True while only the tricky part is on screen, rather than the whole song.
    @Published private(set) var isPractising = false
    @Published private(set) var partNotesHit: Int?
    /// Notes right in the whole song, out of the notes that have gone by.
    @Published private(set) var songTally: (right: Int, of: Int)?
    @Published private(set) var hitEveryNote = false

    @Published var speed = saved("speed", 0.7) { didSet { if speed != oldValue { save("speed", speed); stop() } } }
    @Published var pianoIsOn = saved("piano", true) { didSet { save("piano", pianoIsOn); player.pianoIsOn = pianoIsOn } }
    /// Whether the singer hears their own voice in their headphones.
    @Published var hearsMyself = saved("hearMyself", false) { didSet { save("hearMyself", hearsMyself); updateHeadphones() } }
    /// How many decibels to turn the voice up by in the headphones.
    @Published var myVolume = saved("myVolume", 24.0) { didSet { save("myVolume", myVolume); headphones?.volume = myVolume } }
    @Published var lineIsHidden = saved("hideLine", false) { didSet { save("hideLine", lineIsHidden) } }
    /// Extra delay in milliseconds, on top of what macOS reports.
    @Published var extraDelay = saved("extraDelay", 0.0) { didSet { save("extraDelay", extraDelay) } }

    @Published private(set) var output = AudioDevice.Kind.headphones
    @Published private(set) var microphoneIsBlocked = false
    @Published private(set) var microphoneProblem: String?
    @Published var message: String?

    let listener = Listener()
    private var player = BackingPlayer()
    private var microphone: Microphone?
    private var headphones: Headphones?
    private var samplesAtLastCheck = -1
    private var outputDevice: AudioDevice?
    private var timer: Timer?
    private var attempt = 0
    private var reachedEnd = false
    private var wholeSongPlace: (Performance?, Double) = (nil, 0)
    private let log = Logger(subsystem: "singing-project.do-re-mi", category: "sound")

    var wholeSong: Score { songs[songIndex] }
    /// What's on screen: the whole song or just the tricky part.
    var score: Score { isPractising ? tricky?.score ?? wholeSong : wholeSong }

    init() { loadSongs() }

    // MARK: Microphone

    func begin() async {
        guard timer == nil else { return }
        outputDevice = .defaultOutput
        output = outputDevice?.outputKind ?? .headphones
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkSound() }
        }
        microphoneIsBlocked = await !AVCaptureDevice.requestAccess(for: .audio)
        checkSound()
    }

    /// Once a second: notice new headphones, a new microphone, or one that has stopped working.
    private func checkSound() {
        defer { updateHeadphones() }
        let device = AudioDevice.defaultOutput
        output = device?.outputKind ?? .headphones
        if device != outputDevice {
            outputDevice = device
            headphones = nil
            if state == .playing { stop() }
        }

        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        microphoneIsBlocked = false
        let wanted = AudioDevice.microphone
        let heard = microphone?.samplesHeard ?? 0
        if let microphone, microphone.device == wanted, heard > samplesAtLastCheck {
            if samplesAtLastCheck <= 0, heard > 0 {
                log.notice("Listening: \(microphone.summary, privacy: .public), level \(Int(self.listener.latest.level)) dB")
            }
            samplesAtLastCheck = heard
            return
        }
        (microphone, headphones) = (nil, nil)
        samplesAtLastCheck = -1
        guard let wanted else {
            microphoneProblem = "No microphone found. Plug one in."
            return
        }
        do {
            let listener = listener
            microphone = try Microphone(device: wanted) { reading, time in listener.hear(reading, at: time) }
            microphoneProblem = nil
        } catch {
            microphoneProblem = error.localizedDescription
            log.error("Microphone: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Starts or stops the singer's voice in their headphones. Never through speakers, where it would squeal.
    private func updateHeadphones() {
        guard hearsMyself, output != .speakers, let microphone, let outputDevice else { return headphones = nil }
        guard headphones?.isRunning != true else { return }
        do {
            headphones = try Headphones(microphone: microphone, output: outputDevice, volume: myVolume)
            log.notice("Voice in headphones: on")
        } catch {
            headphones = nil
            log.error("Voice in headphones: \(error.localizedDescription, privacy: .public)")
        }
    }

    func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    // MARK: Playing

    /// Plays from the place on screen.
    func playOrStop() {
        if state == .stopped { play(from: lookBackBeat) } else { stop() }
    }

    func startOver() {
        stop()
        play(from: 0)
    }

    private func play(from place: Double) {
        let from = score.startingPoint(near: place)
        state = .preparing
        if from == 0 { performance = nil }
        (partNotesHit, hitEveryNote) = (nil, false)
        lookBackBeat = from
        attempt += 1
        let (score, speed, thisAttempt) = (score, speed, attempt)
        Task {
            do {
                let backing = try await Task.detached { try Backing(score: score, speed: speed, from: from) }.value
                guard attempt == thisAttempt, state == .preparing else { return }
                // Start fresh each time, so that newly plugged-in headphones are picked up.
                player = BackingPlayer()
                player.pianoIsOn = pianoIsOn
                let start = try player.play(backing)
                let clock = SongClock(start: start, beatsPerSecond: backing.beatsPerSecond, countIn: backing.countIn,
                                      outputDelay: (outputDevice?.delay(input: false) ?? 0) + extraDelay / 1000, from: from)
                let performance = Performance(score: score, clock: clock, continuing: performance)
                self.performance = performance
                listener.performance = performance
                state = .playing
                let seconds = (backing.countIn + score.length - from) / backing.beatsPerSecond + 1.3
                try await Task.sleep(for: .seconds(seconds))
                if attempt == thisAttempt, state == .playing { stop() }
            } catch {
                guard attempt == thisAttempt else { return }
                stop()
                message = "The music couldn't start. \(error.localizedDescription)"
            }
        }
    }

    func stop() {
        guard state != .stopped else { return }
        let wasPlaying = state == .playing
        attempt += 1
        state = .stopped
        listener.performance = nil
        player.stop()
        guard wasPlaying, let performance else { return }
        performance.finish()
        if timer != nil { keepLine(performance) }
        // Stay where the singer stopped, ready to carry on. After a whole song, go back to the start.
        let beat = performance.clock.beat(at: CACurrentMediaTime())
        reachedEnd = beat >= performance.score.length
        lookBackBeat = reachedEnd ? 0 : max(beat, performance.clock.from)
        review(performance)
    }

    /// Keeps the lines from the last ten goes on this Mac, to check the scoring against real singing.
    private func keepLine(_ performance: Performance) {
        let about = "\(performance.score.title),from \(isPractising ? tricky?.part.start ?? 0 : 0),beats per second \(performance.clock.beatsPerSecond)"
        // This takes a moment, so do it in the background.
        Task.detached { [log] in
            log.notice("Sang \(performance.summary, privacy: .public)")
            let folder = URL.applicationSupportDirectory.appending(path: "Do-Re-Mi/Lines"), files = FileManager.default
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current))
            try? "\(about)\n\(performance.line)\n".write(to: folder.appending(path: name + ".csv"), atomically: true, encoding: .utf8)
            let old = ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "csv" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.dropLast(10)
            for file in old { try? files.removeItem(at: file) }
        }
    }

    // MARK: The tricky part

    private func review(_ performance: Performance) {
        if !isPractising { songTally = performance.tally }
        if isPractising {
            partNotesHit = performance.notesHit
        } else if let part = performance.trickyPart() {
            setTricky(part)
            // At the end of the song, show what went wrong.
            if reachedEnd { lookBackBeat = part.firstNote }
        } else if performance.notesHit == score.syllableCount {
            (tricky, hitEveryNote) = (nil, true)
        }
    }

    private func setTricky(_ part: TrickyPart) {
        let score = wholeSong.only(part)
        let bar = wholeSong.barlines.filter { $0 > 0.001 && $0 <= part.start + 0.001 }.count + 1
        tricky = Tricky(part: part, score: score, name: score.firstWords().map { "“\($0)”" } ?? "from bar \(bar).")
        hitEveryNote = false
    }

    /// Plays only the tricky part.
    func practise(_ tricky: Tricky) {
        stop()
        // Keep the singer's place in the whole song.
        if !isPractising { wholeSongPlace = (performance, reachedEnd ? 0 : lookBackBeat) }
        (isPractising, performance) = (true, nil)
        play(from: 0)
    }

    /// Shows the whole song again, where the singer left it. The tricky part is still on offer.
    func backToWholeSong() {
        stop()
        (isPractising, partNotesHit) = (false, nil)
        (performance, lookBackBeat) = wholeSongPlace
    }

    /// The song or its words have changed, so the old tricky part no longer fits.
    private func forgetTricky() {
        (isPractising, tricky, partNotesHit, hitEveryNote, songTally) = (false, nil, nil, false, nil)
    }

    private func startAgain() {
        stop()
        forgetTricky()
        performance = nil
        lookBackBeat = 0
        save("song", score.title)
    }

    // MARK: Songs

    private static let songsFolder = URL.applicationSupportDirectory.appending(path: "Do-Re-Mi/Songs")

    private func loadSongs() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.songsFolder, includingPropertiesForKeys: nil)) ?? []
        songs += files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { try? Self.load($0).score }
        for i in songs.indices where songs[i].title.hasSuffix("(MIDI)") { songs[i].borrowWords(from: songs) }
        for i in songs.indices { useSavedWords(&songs[i]) }
        let title = saved("song", "")
        songIndex = songs.firstIndex { $0.title == title } ?? 0
    }

    /// Words the singer has typed or pasted in, kept on this Mac.
    private func useSavedWords(_ score: inout Score) {
        if let text = saved("words", [String: String]())[score.title] { score.setWords(text) }
    }

    func setWords(_ text: String) {
        stop()
        forgetTricky()
        (performance, lookBackBeat) = (nil, 0)
        songs[songIndex].setWords(text)
        var all = saved("words", [String: String]())
        all[score.title] = text
        save("words", all)
    }

    private static func load(_ file: URL) throws -> MusicXML.Result {
        ["mid", "midi"].contains(file.pathExtension.lowercased()) ? try MIDISong.load(file) : try MusicXML.load(file)
    }

    func openSong() {
        stop()
        let panel = NSOpenPanel()
        panel.message = "Choose a MusicXML or MIDI file."
        panel.allowedContentTypes = ["musicxml", "mxl", "xml", "mid", "midi"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            let result = try Self.load(file)
            var score = result.score
            if score.title.hasSuffix("(MIDI)") { score.borrowWords(from: songs) }
            useSavedWords(&score)
            // Keep a copy, so the song is still there next time.
            try FileManager.default.createDirectory(at: Self.songsFolder, withIntermediateDirectories: true)
            let copy = Self.songsFolder.appending(path: file.lastPathComponent)
            if copy.standardizedFileURL != file.standardizedFileURL {
                try Data(contentsOf: file).write(to: copy, options: .atomic)
            }
            let builtIn = Exercises.all.count
            if let old = songs.indices.first(where: { $0 >= builtIn && songs[$0].title == score.title }) {
                songs[old] = score
                songIndex = old
                startAgain()
            } else {
                songs.append(score)
                songIndex = songs.count - 1
            }
            if !result.warnings.isEmpty { message = result.warnings.joined(separator: "\n") }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Shows a made-up performance, for checking how the screen looks.
    func pretend(song: Int, performance: Performance?, state: State, output: AudioDevice.Kind, after wholeSong: Performance? = nil) {
        songIndex = song
        forgetTricky()
        (self.performance, self.state, self.output) = (performance, state, output)
        guard let wholeSong, let part = wholeSong.trickyPart() else { return }
        setTricky(part)
        songTally = wholeSong.tally
        isPractising = performance?.score.length != self.wholeSong.length
        partNotesHit = isPractising ? performance?.notesHit : nil
        lookBackBeat = isPractising ? 0 : part.firstNote
    }
}

private func saved<T>(_ key: String, _ fallback: T) -> T { UserDefaults.standard.object(forKey: key) as? T ?? fallback }
private func save(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }
