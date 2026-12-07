import Foundation
import Testing
@testable import SingCore

// MARK: - A simulated singer

/// Makes the sound of a sung "ah". `pitch` gives the MIDI note at each moment, or nil for silence.
func sing(seconds: Double, sampleRate: Double = 44100, noise: Double = 0.004, _ pitch: (Double) -> Double?) -> [Float] {
    var random = SeededRandom(), phase = 0.0
    return (0..<Int(seconds * sampleRate)).map { i in
        let time = Double(i) / sampleRate
        var sample = Double.random(in: -noise...noise, using: &random)
        if let midi = pitch(time) {
            let hz = Pitch.hz(midi: midi)
            phase += 2 * .pi * hz / sampleRate
            for harmonic in 1...20 where Double(harmonic) * hz < 5000 {
                let at = Double(harmonic) * hz
                let shape = 1 / (1 + pow((at - 700) / 110, 2)) + 0.5 / (1 + pow((at - 1150) / 120, 2)) + 0.08
                sample += 0.15 * shape / Double(harmonic) * sin(Double(harmonic) * phase)
            }
        }
        return Float(sample)
    }
}

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64 = 42
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state ^ (state >> 33)
    }
}

/// Runs sound through the real detector, the same way the microphone does.
func listen(to sound: [Float], sampleRate: Double = 44100, _ each: (_ time: Double, _ midi: Double?) -> Void) {
    let detector = PitchDetector(sampleRate: sampleRate)
    sound.withUnsafeBufferPointer { sound in
        for end in stride(from: detector.window, through: sound.count, by: 512) {
            let middle = Double(end - detector.window / 2) / sampleRate
            each(middle, detector.read(sound.baseAddress! + end - detector.window).midi)
        }
    }
}

/// Sings a whole score through the detector and the judge, changing the voice with `adjust`.
func perform(_ score: Score, speed: Double = 1, lateBy late: Double = 0, adjust: @escaping (Double) -> Double) -> [Verdict: Int] {
    let clock = SongClock(start: 0, beatsPerSecond: score.tempo / 60 * speed, countIn: 4, outputDelay: 0.02)
    let performance = Performance(score: score, clock: clock)
    let seconds = (score.length + 4) / clock.beatsPerSecond + 0.1
    let sound = sing(seconds: seconds) { time in
        score.note(at: clock.beat(at: time - late)).map { adjust(Double($0.midi)) }
    }
    listen(to: sound) { time, midi in performance.hear(midi, at: time) }
    return Dictionary(grouping: performance.points.filter { $0.position != nil }, by: \.verdict).mapValues(\.count)
}

func share(_ verdict: Verdict, of counts: [Verdict: Int]) -> Double {
    let judged = counts.filter { $0.key != .notJudged }.values.reduce(0, +)
    return Double(counts[verdict] ?? 0) / Double(max(judged, 1))
}

// MARK: - Hearing notes

@Test(arguments: [44100.0, 48000, 96000]) func hearsTheRightNote(sampleRate: Double) {
    for note in stride(from: 43.0, through: 81, by: 1) {
        var errors: [Double] = []
        listen(to: sing(seconds: 0.4, sampleRate: sampleRate) { _ in note }, sampleRate: sampleRate) { _, midi in
            errors.append(midi.map { abs($0 - note) } ?? 99)
        }
        #expect(errors.allSatisfy { $0 < 0.1 }, "MIDI note \(note): worst error \(errors.max()!)")
    }
}

@Test func ignoresSilenceAndNoise() {
    listen(to: sing(seconds: 0.5, noise: 0.0005) { _ in nil }) { _, midi in #expect(midi == nil) }
    listen(to: sing(seconds: 0.5, noise: 0.2) { _ in nil }) { _, midi in #expect(midi == nil) }
}

@Test func hearsThroughMainsHum() {
    let voice = sing(seconds: 0.4) { _ in 60 }
    let hum = voice.indices.map { Float(0.02 * sin(2 * .pi * 60 * Double($0) / 44100)) + 0.05 }
    listen(to: zip(voice, hum).map(+)) { _, midi in #expect(abs((midi ?? 0) - 60) < 0.2) }
}

// MARK: - Placing notes on the staff

@Test func sharpsAndFlatsLandOnTheirNotes() {
    let fSharp = ScoreNote(start: 0, beats: 1, step: 3, octave: 4, alter: 1)
    let gSharp = ScoreNote(start: 0, beats: 1, step: 4, octave: 4, alter: 1)
    let bFlat = ScoreNote(start: 0, beats: 1, step: 6, octave: 4, alter: -1)
    #expect((fSharp.midi, gSharp.midi, bFlat.midi) == (66, 68, 70))
    #expect((fSharp.name, gSharp.name, bFlat.name) == ("fa♯", "so♯", "ti♭"))
    for note in [fSharp, gSharp, bFlat] {
        #expect(Staff.position(midi: Double(note.midi), target: note) == Double(note.staffPosition))
        #expect(Staff.position(midi: Double(note.midi) - 1, target: note) < Double(note.staffPosition))
        #expect(Staff.position(midi: Double(note.midi) + 1, target: note) > Double(note.staffPosition))
    }
}

@Test func higherSingingIsAlwaysDrawnHigher() {
    for target in [nil] + Exercises.scale.notes.map(Optional.some) {
        let places = stride(from: 40.0, through: 90, by: 0.25).map { Staff.position(midi: $0, target: target) }
        #expect(zip(places, places.dropFirst()).allSatisfy(<))
    }
}

// MARK: - Judging a performance

@Test func goodSingingIsGreen() {
    for score in Exercises.all {
        #expect(share(.onNote, of: perform(score) { $0 }) > 0.97, "\(score.title)")
        #expect(share(.onNote, of: perform(score, speed: 0.5) { $0 }) > 0.97, "\(score.title) at half speed")
    }
}

@Test func anOctaveLowerOrHigherCounts() {
    #expect(share(.onNote, of: perform(Exercises.scale) { $0 - 12 }) > 0.97)
    #expect(share(.onNote, of: perform(Exercises.scale) { $0 + 12 }) > 0.97)
}

@Test func wrongNotesShowWhichWayToMove() {
    #expect(share(.tooLow, of: perform(Exercises.scale) { $0 - 1 }) > 0.97)
    #expect(share(.tooHigh, of: perform(Exercises.scale) { $0 + 1 }) > 0.97)
    #expect(share(.tooLow, of: perform(Exercises.twinkle) { $0 - 12.8 }) > 0.97)
}

@Test func startingANoteSlightlyLateIsForgiven() {
    #expect(share(.onNote, of: perform(Exercises.twinkle, lateBy: 0.06) { $0 }) > 0.97)
}

@Test func oneStrayReadingDoesNotMoveTheOctave() {
    var follower = OctaveFollower()
    #expect(follower.follow(60, target: 60, at: 0) == 60)
    #expect(follower.follow(48, target: 60, at: 0.01) == 48)
    #expect(follower.follow(60, target: 60, at: 0.02) == 60)
    _ = follower.follow(48, target: 60, at: 1)
    #expect(follower.follow(48, target: 60, at: 1.4) == 60)
}

@Test func exercisesFillTheirBars() {
    for score in Exercises.all {
        let filled = score.notes.map(\.beats).reduce(0, +) + score.rests.map(\.beats).reduce(0, +)
        #expect(filled == score.length)
        #expect(score.barlines.last == score.length)
    }
}

// MARK: - Reading song files

/// A made-up tune with a pickup, words, a tie, a dot, sharps, a chord, a grace note and a second voice.
let sampleSong = """
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 4.0 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">
<score-partwise version="4.0"><work><work-title>Test tune</work-title></work>
<part-list><score-part id="P1"><part-name>Piano</part-name></score-part><score-part id="P2"><part-name>Voice</part-name></score-part></part-list>
<part id="P1"><measure number="1"><attributes><divisions>1</divisions></attributes><note><pitch><step>C</step><octave>2</octave></pitch><duration>1</duration><voice>1</voice></note></measure></part>
<part id="P2">
<measure number="0"><attributes><divisions>2</divisions><key><fifths>0</fifths></key><time><beats>2</beats><beat-type>4</beat-type></time></attributes>
<direction><sound tempo="120"/></direction>
<note><pitch><step>G</step><octave>4</octave></pitch><duration>2</duration><voice>1</voice><type>quarter</type><lyric number="1"><syllabic>begin</syllabic><text>Hel</text></lyric><lyric number="2"><text>Two</text></lyric></note></measure>
<measure number="1">
<note><grace/><pitch><step>A</step><octave>4</octave></pitch><voice>1</voice><type>eighth</type></note>
<note><pitch><step>F</step><alter>1</alter><octave>4</octave></pitch><duration>3</duration><voice>1</voice><type>quarter</type><dot/><lyric number="1"><syllabic>end</syllabic><text>lo</text></lyric></note>
<note><pitch><step>F</step><alter>1</alter><octave>4</octave></pitch><duration>1</duration><tie type="start"/><voice>1</voice><type>eighth</type></note>
<backup><duration>4</duration></backup>
<note><pitch><step>C</step><octave>3</octave></pitch><duration>4</duration><voice>2</voice><type>half</type></note></measure>
<measure number="2">
<note><pitch><step>F</step><alter>1</alter><octave>4</octave></pitch><duration>1</duration><tie type="stop"/><voice>1</voice><type>eighth</type></note>
<note><rest/><duration>1</duration><voice>1</voice><type>eighth</type></note>
<note><pitch><step>F</step><octave>4</octave></pitch><duration>2</duration><voice>1</voice><type>quarter</type></note>
<note><chord/><pitch><step>B</step><alter>-1</alter><octave>4</octave></pitch><duration>2</duration><voice>1</voice><type>quarter</type></note>
<direction><sound tocoda="coda"/></direction></measure>
</part></score-partwise>
"""

func checkSampleSong(_ result: MusicXML.Result) {
    let score = result.score
    #expect(score.title == "Test tune")
    #expect(score.notes.map(\.midi) == [67, 66, 66, 66, 70])
    #expect(score.notes.map(\.start) == [0, 1, 2.5, 3, 4])
    #expect(score.notes.map(\.beats) == [1, 1.5, 0.5, 0.5, 1])
    #expect(score.notes.map(\.word) == ["Hel", "lo", nil, nil, nil])
    #expect(score.notes.map(\.wordContinues) == [true, false, false, false, false])
    #expect(score.notes.map(\.isTiedFromPrevious) == [false, false, false, true, false])
    #expect(score.notes.map(\.printedSign) == [nil, "♯", nil, nil, "♭"])
    #expect(score.notes[1].dots == 1)
    #expect(score.rests == [ScoreRest(start: 3.5, beats: 0.5, shape: .eighth)])
    #expect(score.barlines == [1, 3, 5])
    #expect((score.tempo, score.beatsPerBar, score.length) == (120, 2, 5))
    #expect(result.warnings.count == 1)
}

/// A voice with two verses and two endings, over a piano with both hands, chords and a tie.
@Test func playsTheTuneAndHarmoniesWithRepeats() throws {
    func note(_ step: String, _ octave: Int, _ beats: Int, voice: Int = 1, _ extra: String = "", chord: Bool = false) -> String {
        "<note>\(chord ? "<chord/>" : "")<pitch><step>\(step)</step><octave>\(octave)</octave></pitch><duration>\(beats)</duration>\(extra)<voice>\(voice)</voice></note>"
    }
    func words(_ one: String, _ two: String) -> String { "<lyric number=\"1\"><text>\(one)</text></lyric><lyric number=\"2\"><text>\(two)</text></lyric>" }
    let start = "<attributes><divisions>1</divisions><time><beats>2</beats><beat-type>4</beat-type></time></attributes>"
    let first = "<barline location=\"left\"><ending number=\"1\" type=\"start\"/></barline>"
    let firstEnd = "<barline location=\"right\"><ending number=\"1\" type=\"stop\"/><repeat direction=\"backward\"/></barline>"
    let second = "<barline location=\"left\"><ending number=\"2\" type=\"start\"/></barline>"
    let secondEnd = "<barline location=\"right\"><ending number=\"2\" type=\"discontinue\"/></barline>"
    let song = """
    <score-partwise><part id="P1">
    <measure>\(start)\(note("G", 4, 2, words("one", "two")))</measure>
    <measure>\(first)\(note("A", 4, 2))\(firstEnd)</measure>
    <measure>\(second)\(note("B", 4, 2))\(secondEnd)</measure>
    </part><part id="P2">
    <measure>\(start)\(note("E", 4, 1))\(note("G", 4, 1, chord: true))\(note("E", 4, 1))<backup><duration>2</duration></backup>\(note("C", 3, 2, voice: 5, "<tie type=\"start\"/>"))</measure>
    <measure>\(note("C", 3, 2, voice: 5, "<tie type=\"stop\"/>"))</measure>
    <measure>\(note("D", 3, 2, voice: 5))</measure>
    </part></score-partwise>
    """
    let result = try MusicXML.parse(Data(song.utf8)), score = result.score
    #expect(score.notes.map(\.midi) == [67, 69, 67, 71])
    #expect(score.notes.map(\.word) == ["one", nil, "two", nil])
    #expect(score.length == 8 && score.barlines == [2, 4, 6, 8] && result.warnings.isEmpty)
    let played = Set(score.piano.map { [$0.start, $0.beats, Double($0.midi)] })
    #expect(played == [[0, 1, 64], [0, 2, 67], [1, 1, 64], [0, 4, 48], [2, 2, 69], [4, 1, 64], [4, 2, 67], [5, 1, 64], [4, 2, 48], [6, 2, 50], [6, 2, 71]])
}

@Test func readsMusicXML() throws {
    checkSampleSong(try MusicXML.parse(Data(sampleSong.utf8)))
}

@Test func usesMuseScoresSpeedWhenTheFileHasNone() throws {
    let silent = sampleSong.replacingOccurrences(of: #"<sound tempo="120"/>"#, with: "")
    #expect(try MusicXML.parse(Data(silent.utf8)).score.tempo == 120)
}

@Test func readsCompressedMusicXML() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder.appending(path: "META-INF"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data(sampleSong.utf8).write(to: folder.appending(path: "my song.xml"))
    try Data(#"<container><rootfiles><rootfile full-path="my song.xml"/></rootfiles></container>"#.utf8)
        .write(to: folder.appending(path: "META-INF/container.xml"))
    let zip = Process()
    zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    zip.currentDirectoryURL = folder
    zip.arguments = ["-q", "-r", "song.mxl", "META-INF", "my song.xml"]
    try zip.run()
    zip.waitUntilExit()
    checkSampleSong(try MusicXML.load(folder.appending(path: "song.mxl")))
}

@Test func singingASongWithSharpsIsGreen() throws {
    let score = try MusicXML.parse(Data(sampleSong.utf8)).score
    #expect(share(.onNote, of: perform(score, speed: 0.5) { $0 }) > 0.95)
}

@Test func explainsFilesItCannotRead() {
    for text in ["not music", "<html/>", "<score-partwise/>", "<score-partwise><part/></score-partwise>"] {
        #expect(throws: MusicXML.Failure.self) { try MusicXML.parse(Data(text.utf8)) }
    }
}

/// Two tracks: a tune with an F♯ and a B♭ over one long low note, at 96 beats a minute in 3/4.
@Test func readsMIDIFiles() throws {
    func track(_ bytes: [UInt8]) -> [UInt8] { Array("MTrk".utf8) + [0, 0, 0, UInt8(bytes.count + 4)] + bytes + [0, 0xFF, 0x2F, 0] }
    let tune: [UInt8] = [0, 0xFF, 0x51, 3, 0x09, 0x89, 0x68, 0, 0xFF, 0x58, 4, 3, 2, 24, 8,
                         0, 0x90, 60, 80, 96, 0x80, 60, 0, 0, 0x90, 66, 80, 96, 0x80, 66, 0, 0, 0x90, 70, 80, 96, 0x80, 70, 0]
    let low: [UInt8] = [0, 0x91, 48, 80, 0x82, 0x20, 0x81, 48, 0]
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mid")
    try Data(Array("MThd".utf8) + [0, 0, 0, 6, 0, 1, 0, 2, 0, 96] + track(tune) + track(low)).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }

    var score = try MIDISong.load(file).score
    #expect(score.notes.map(\.name) == ["do", "fa♯", "ti♭"])
    #expect(score.notes.map(\.start) == [0, 1, 2])
    #expect((score.tempo.rounded(), score.beatsPerBar, score.length) == (96, 3, 3))
    #expect(Set(score.piano.map(\.midi)) == [60, 66, 70, 48])
    #expect(score.piano.first { $0.midi == 48 }?.beats == 3)

    var words = score.notes
    words[0].word = "one"
    words[1].word = "two"
    score.borrowWords(from: [Score(title: "Words", notes: words, barlines: [3], length: 3)])
    #expect(score.notes.map(\.word) == ["one", "two", nil])
    #expect(throws: MusicXML.Failure.self) { try MIDISong.load(URL(fileURLWithPath: "/etc/hosts")) }
}

@Test func putsWordsUnderTheRightNotes() throws {
    // The way words come out when copied from printed sheet music.
    let parts = Score.syllables("sun - \n shine, ____ on   a gol–den-\ngate - ")
    #expect(parts.map(\.word) == ["sun", "shine,", "on", "a", "gol", "den", "gate"])
    #expect(parts.map(\.continues) == [true, false, false, false, true, true, true])

    var score = try MusicXML.parse(Data(sampleSong.utf8)).score
    #expect(score.syllableCount == 4)
    score.setWords("gol - den sun shine")
    // The tied note gets no word of its own.
    #expect(score.notes.map(\.word) == ["gol", "den", "sun", nil, "shine"])
    #expect(score.words == "gol-den sun shine")
}

// MARK: - The tricky part

/// Sings a song perfectly, except where `pitch` says otherwise. Nil means silence.
private func session(_ score: Score, until end: Double? = nil, pitch: (ScoreNote) -> Double?) -> Performance {
    let clock = SongClock(start: 0, beatsPerSecond: score.tempo / 60, countIn: 4, outputDelay: 0)
    let performance = Performance(score: score, clock: clock)
    for time in stride(from: 0, to: ((end ?? score.length) + 4.5) / clock.beatsPerSecond, by: 0.0116) {
        performance.hear(score.note(at: clock.beat(at: time)).flatMap(pitch), at: time)
    }
    return performance
}

@Test func findsThePartWithTheMostMisses() throws {
    let song = Exercises.twinkle
    let performance = session(song) { Double($0.midi) + (18..<26 ~= $0.start ? 1.5 : $0.start == 2 ? -1.5 : 0) }
    let part = try #require(performance.trickyPart())
    let seconds = (part.end - part.start) / performance.clock.beatsPerSecond
    #expect((10...15).contains(seconds))
    #expect(part.firstNote <= 18 && part.end >= 26)
    #expect(part.missed == song.notes.filter { 18..<26 ~= $0.start }.count)

    // It lasts exactly as long, and sings the same notes.
    let short = song.only(part)
    #expect(short.length == part.end - part.start)
    #expect(short.notes.count == part.notes)
    #expect(short.notes.map(\.midi) == song.notes.filter { part.firstNote..<part.end ~= $0.start }.map(\.midi))
    #expect(session(short) { Double($0.midi) }.notesHit == part.notes)
}

@Test func offersNothingWhenThereIsNothingToFix() {
    let song = Exercises.twinkle
    #expect(session(song) { Double($0.midi) }.trickyPart() == nil)
    #expect(session(song) { Double($0.midi) }.notesHit == song.syllableCount)
    #expect(session(song) { _ in nil }.trickyPart() == nil)
    #expect(session(song) { _ in nil }.notesHit == nil)
    // Stopping after a few seconds isn't enough to go on.
    #expect(session(song, until: 6) { Double($0.midi) + 1.5 }.trickyPart() == nil)
}

@Test func aLeadInKeepsTheBeatButLeavesOutTheTuneBefore() {
    var notes = (0..<8).map { ScoreNote(start: Double($0), beats: 1, step: $0 % 7, octave: 4) }
    notes[3].word = "go"
    var song = Score(title: "Test", notes: notes, barlines: [4, 8], length: 8)
    song.piano = song.notes.map { PianoNote(start: $0.start, beats: 1, midi: $0.midi) } + [PianoNote(start: 2, beats: 4, midi: 36)]
    let part = song.only(TrickyPart(start: 0, firstNote: 3, end: 5, missed: 1, notes: 2))
    #expect(part.notes.map(\.start) == [3, 4])
    #expect(part.firstWords() == "go")
    #expect(part.length == 5)
    #expect(part.piano.sorted { $0.start < $1.start }.map(\.start) == [2, 3, 4])
    #expect(part.piano.first { $0.midi == 36 }?.beats == 3)
}

// MARK: - Carrying on from the middle

@Test func carryingOnKeepsWhatWasAlreadySung() {
    let song = Exercises.twinkle
    func go(from: Double, to end: Double, after earlier: Performance? = nil, off: Double = 0) -> Performance {
        let clock = SongClock(start: 100, beatsPerSecond: 2, countIn: 4, outputDelay: 0, from: from)
        let performance = Performance(score: song, clock: clock, continuing: earlier)
        for time in stride(from: 100, to: 100 + (end - from + 4) / 2, by: 0.0116) {
            performance.hear(song.note(at: clock.beat(at: time)).map { Double($0.midi) + off }, at: time)
        }
        performance.finish()
        return performance
    }
    func ids(_ beats: Range<Double>) -> Set<Int> { Set(song.notes.filter { beats.contains($0.start) }.map(\.id)) }

    let first = go(from: 0, to: 17.5, off: 1.5)
    #expect(first.missedNotes(before: .infinity) == ids(0..<17))
    #expect(first.notesHit == nil)
    let second = go(from: 16, to: song.length + 1, after: first)
    #expect(second.missedNotes(before: .infinity) == ids(0..<16))
    #expect(second.notesHit == song.syllableCount - ids(0..<16).count)
    #expect(second.hitNotes(before: .infinity) == ids(16..<song.length))
    #expect(second.points.map(\.beat) == second.points.map(\.beat).sorted())
    // Going back over a few bars only replaces those bars.
    let third = go(from: 8, to: 12, after: second)
    #expect(third.missedNotes(before: .infinity) == ids(0..<8).union(ids(12..<16)))
    // Starting in the middle doesn't count the notes before it as missed.
    #expect(go(from: 16, to: 24).missedNotes(before: .infinity).isEmpty)
}

@Test func picksUpTheSongBetweenWords() {
    var notes = (0..<16).map { ScoreNote(start: Double($0), beats: 1, step: 0, octave: 4) }
    notes[7].wordContinues = true
    notes[12].isTiedFromPrevious = true
    let song = Score(title: "Test", notes: notes, barlines: [4, 8, 12, 16], length: 16)
    #expect(song.startingPoint(near: 0) == 0)
    #expect(song.startingPoint(near: 3.9) == 0)
    #expect(song.startingPoint(near: 5.5) == 4)
    #expect(song.startingPoint(near: 9) == 4)
    #expect(song.startingPoint(near: 16) == 4)
}

// MARK: - Real voices: quiet, and a little late

/// Quick notes, like the eighth notes in "Do-Re-Mi" at full speed.
private let quickTune = Score(title: "Quick", notes: (0..<40).map { ScoreNote(start: Double($0) / 2, beats: 0.5, step: [0, 1, 2, 3, 4, 3, 2, 1][$0 % 8], octave: 4) },
                              barlines: Array(stride(from: 4, through: 20, by: 4)), length: 20, tempo: 112)

/// Sings through the real detector, sliding between notes over 50 ms, and returns how many notes were hit.
private func notesHit(lateBy late: Double = 0, volume: Float = 1, off: Double = 0) -> Int {
    let clock = SongClock(start: 0, beatsPerSecond: 112.0 / 60, countIn: 4, outputDelay: 0)
    let performance = Performance(score: quickTune, clock: clock)
    var voice: Double?
    let sound = sing(seconds: 24 / clock.beatsPerSecond + 0.3, noise: 0.00005) { time in
        guard let target = quickTune.note(at: clock.beat(at: time - late)).map({ Double($0.midi) + off }) else { return nil }
        voice = voice.map { $0 + (target - $0) / (0.015 * 44100) } ?? target
        return voice
    }
    listen(to: sound.map { $0 * volume }) { time, midi in performance.hear(midi, at: time) }
    return performance.notesHit ?? 0
}

@Test func quickNotesSungALittleLateStillCount() {
    #expect(notesHit(lateBy: 0.15) >= 38)
    #expect(notesHit(off: 1) == 0)
    #expect(notesHit(off: -1) == 0)
}

@Test func hearsQuietSinging() { #expect(notesHit(volume: 0.01) >= 38) }

@Test func ignoresPianoLeakingFromHeadphones() {
    let detector = PitchDetector(sampleRate: 44100), voice = sing(seconds: 2, noise: 0.00005) { _ in 60 }
    func timesHeard(_ sound: [Float]) -> Int {
        sound.withUnsafeBufferPointer { sound in
            stride(from: 0, to: sound.count - detector.window, by: 512).filter { detector.read(sound.baseAddress! + $0).midi != nil }.count
        }
    }
    #expect(timesHeard(voice) > 150)
    #expect(timesHeard(voice.map { $0 * 0.01 }) == 0)
}

// MARK: - Hearing yourself

/// Feeds numbered samples from a microphone to headphones and returns the gaps in what came out, and the longest wait.
private func passThrough(microphoneChunk: Int, headphoneChunk: Int, microphoneSpeed: Double = 1, spare: Int) -> (breaks: Int, lag: Int) {
    var voice = HeadphoneVoice(sampleRate: 44100, spare: spare), expected: Int?, breaks = 0, lag = 0
    for turn in 1...(44100 * 60 / headphoneChunk) {
        let end = Int(Double(turn * headphoneChunk) * microphoneSpeed) / microphoneChunk * microphoneChunk
        guard let start = voice.place(count: headphoneChunk, end: end, chunk: microphoneChunk) else {
            if expected != nil { breaks += 1 }
            expected = nil
            continue
        }
        #expect(start >= 0 && start + headphoneChunk <= end)
        if let expected, expected != start { breaks += 1 }
        expected = start + headphoneChunk
        lag = max(lag, end - start)
    }
    #expect(expected != nil)
    return (breaks, lag)
}

@Test func voiceReachesHeadphonesWithoutLagOrGaps() {
    let interface = passThrough(microphoneChunk: 128, headphoneChunk: 128, spare: 0)
    #expect(interface.breaks == 0)
    #expect(interface.lag == 128)
    // A separate microphone and headphones drift apart, so a rare skip is fine, but the lag mustn't build up.
    for speed in [0.9999, 1, 1.0001] {
        let separate = passThrough(microphoneChunk: 512, headphoneChunk: 128, microphoneSpeed: speed, spare: 256)
        #expect(separate.breaks <= 8)
        #expect(separate.lag < 2200)
    }
}

@Test func voiceInHeadphonesIsNeverTooLoud() {
    func loudest(_ level: Float, volume: Float) -> Float {
        var voice = HeadphoneVoice(sampleRate: 44100, spare: 0)
        return (0..<44100).map { abs(voice.play(level * sin(Float($0) * 0.05), volume: volume)) }.max()!
    }
    #expect(abs(loudest(0.01, volume: 10) - 0.1) < 0.01)
    #expect(loudest(1, volume: 250) <= HeadphoneVoice.ceiling + 0.001)
}

// MARK: - Quick notes with words

/// Sings the quick tune the way people do: a consonant, a scoop up to the note, and never quite on time or perfectly in tune.
/// `wrong` changes the note aimed for.
private func quickNotesHit(lateBy late: Double, seed: UInt64 = 42, wrong: (Int) -> Double = { _ in 0 }) -> Int {
    let clock = SongClock(start: 0, beatsPerSecond: 112.0 / 60, countIn: 4, outputDelay: 0)
    let performance = Performance(score: quickTune, clock: clock)
    var random = SeededRandom(state: seed)
    let sung = quickTune.notes.map { note in
        (start: (note.start + 4) / clock.beatsPerSecond + late + .random(in: -0.04...0.04, using: &random),
         consonant: Double.random(in: 0.02...0.07, using: &random),
         pitch: Double(note.midi) + wrong(note.id) + .random(in: -0.45...0.45, using: &random))
    }
    var voice = 59.0, i = 0
    let sound = sing(seconds: 24 / clock.beatsPerSecond + 0.5, noise: 0.0005) { time in
        while i + 1 < sung.count, sung[i + 1].start <= time { i += 1 }
        guard time >= sung[i].start, time < sung[i].start + 0.35 else { return nil }
        let into = time - sung[i].start
        voice += (sung[i].pitch - 0.6 * exp(-into / 0.05) - voice) / (0.025 * 44100)
        return into < sung[i].consonant ? nil : voice + 0.15 * sin(time * 35)
    }
    listen(to: sound) { time, midi in performance.hear(midi, at: time) }
    return performance.notesHit ?? 0
}

@Test(arguments: [-0.1, -0.04, 0, 0.05, 0.1, 0.15]) func quickNotesWithWordsCount(late: Double) {
    let hits = (1...5).map { quickNotesHit(lateBy: late, seed: $0 * 977) }
    #expect(hits.min()! >= 38)
}

@Test func wrongQuickNotesAreStillCaught() {
    for (late, off) in [-0.04, 0, 0.05].flatMap({ late in [-2.0, -1, 1, 2].map { (late, $0) } }) {
        let hits = (1...5).map { quickNotesHit(lateBy: late, seed: $0 * 977) { _ in off } }
        #expect(hits.max()! <= 16)
    }
    // A whole note behind, and droning on one note. The tune comes back to that note 5 times.
    #expect(quickNotesHit(lateBy: 0.268) <= 10)
    #expect(quickNotesHit(lateBy: 0) { -Double(quickTune.notes[$0].midi - 60) } <= 7)
}

@Test func measuresHowLateTheSingerIs() {
    let clock = SongClock(start: 0, beatsPerSecond: 112.0 / 60, countIn: 4, outputDelay: 0)
    let performance = Performance(score: quickTune, clock: clock)
    for time in stride(from: 0, to: 24 / clock.beatsPerSecond, by: 0.0116) {
        performance.hear(quickTune.note(at: clock.beat(at: time - 0.12)).map { Double($0.midi) }, at: time)
    }
    #expect(abs(performance.usualLateness - 0.12) < 0.025)
}

@Test func shortNotesNeedFortyPercentAndLongOnesHalf() {
    /// Sings one note right for part of the time it's judged, then a semitone flat.
    func tally(seconds: Double, right: Double) -> Int {
        let score = Score(title: "One", notes: [ScoreNote(start: 0, beats: seconds, step: 0, octave: 4)], barlines: [seconds], length: seconds, tempo: 60)
        let performance = Performance(score: score, clock: SongClock(start: 0, beatsPerSecond: 1, countIn: 0, outputDelay: 0))
        for time in stride(from: 0, to: seconds, by: 0.005) {
            performance.hear(time < 0.1 + (seconds - 0.1) * right ? 60 : 59, at: time)
        }
        #expect(performance.tally.of == 1)
        return performance.tally.right
    }
    #expect(tally(seconds: 0.8, right: 0.44) == 1)
    #expect(tally(seconds: 0.8, right: 0.3) == 0)
    #expect(tally(seconds: 2, right: 0.44) == 0)
    #expect(tally(seconds: 2, right: 0.55) == 1)
}

@Test func missesSayWhichWay() {
    func misses(_ voice: Double?) -> [Int: Verdict] {
        let performance = Performance(score: quickTune, clock: SongClock(start: 0, beatsPerSecond: 112.0 / 60, countIn: 4, outputDelay: 0))
        for time in stride(from: 0, to: 24 * 60 / 112, by: 0.0116) {
            performance.hear(quickTune.note(at: performance.clock.beat(at: time)).flatMap { note in voice.map { Double(note.midi) + $0 } }, at: time)
        }
        return performance.misses(before: .infinity)
    }
    #expect(misses(1).count == 40 && misses(1).values.allSatisfy { $0 == .tooHigh })
    #expect(misses(-1).count == 40 && misses(-1).values.allSatisfy { $0 == .tooLow })
    #expect(misses(nil).count == 40 && misses(nil).values.allSatisfy { $0 == .notJudged })
    #expect(misses(0).isEmpty)
}
