import AppKit
import SingCore
import SwiftUI

/// Checks the piano by listening to it, then saves pictures of the window with a made-up singer.
@MainActor
enum Snapshot {
    static func run(folder: URL) {
        for score in Exercises.all { checkPiano(score) }
        checkPiano(Exercises.twinkle, from: 16)

        let coach = Coach()
        for song in coach.songs.dropFirst(Exercises.all.count) {
            let together = song.piano.map { note in song.piano.filter { $0.start <= note.start && note.start < $0.start + $0.beats }.count }.max() ?? 0
            print("\(song.title): \(song.length) beats at \(song.tempo), \(song.notes.count) notes to sing, \(song.notes.filter { $0.word != nil }.count) with words, \(song.piano.count) piano notes, up to \(together) at once")
        }
        let words = try? MusicXML.parse(Data(sample.utf8)).score
        NSApplication.shared.setActivationPolicy(.prohibited)
        for dark in [false, true] {
            let end = dark ? "-dark" : ""
            coach.pretend(song: 1, performance: nil, state: .stopped, output: .speakers)
            save(coach, time: 0, dark, folder.appending(path: "ready\(end).png"))
            for (index, name) in ["hold", "scale", "twinkle"].enumerated() {
                let time = index == 0 ? 10.4 : 8.3
                coach.pretend(song: index, performance: sing(Exercises.all[index], until: time), state: .playing, output: .headphones)
                save(coach, time: time, dark, folder.appending(path: "\(name)\(end).png"))
            }
            for (index, song) in coach.songs.enumerated().dropFirst(Exercises.all.count) {
                coach.pretend(song: index, performance: sing(song, until: 12), state: .playing, output: .headphones)
                save(coach, time: 12, dark, folder.appending(path: "song\(index)\(end).png"))
            }
            // After a session: the whole song, then the tricky part playing, then the tricky part finished.
            let last = coach.songs.firstIndex { $0.title.hasSuffix("(all pages)") } ?? 2
            coach.pretend(song: last, performance: sing(coach.songs[last], until: 45), state: .playing, output: .headphones)
            save(coach, time: 45, dark, folder.appending(path: "missed\(end).png"))
            let whole = sing(coach.songs[last], until: 400)
            coach.pretend(song: last, performance: whole, state: .stopped, output: .headphones, after: whole)
            save(coach, time: 0, dark, folder.appending(path: "part1\(end).png"))
            if let part = coach.tricky {
                print("Tricky part: beats \(part.part.firstNote) to \(part.part.end), missed \(part.part.missed) of \(part.part.notes), bar starts \(part.part.start)")
                coach.pretend(song: last, performance: sing(part.score, until: 8), state: .playing, output: .headphones, after: whole)
                save(coach, time: 8, dark, folder.appending(path: "part2\(end).png"))
                coach.pretend(song: last, performance: sing(part.score, until: 60), state: .stopped, output: .headphones, after: whole)
                save(coach, time: 0, dark, folder.appending(path: "part3\(end).png"))
            }
            if let words {
                let time = 4.1
                let points = sing(words, until: time)
                let view = StaffView(score: words, beat: points.clock.beat(at: time), points: points.points, live: nil, named: 3)
                    .frame(width: 1180, height: 440).background(Color(nsColor: .textBackgroundColor))
                save(view, dark, folder.appending(path: "words\(end).png"))
            }
        }
    }

    private static func checkPiano(_ score: Score, from: Double = 0) {
        do {
            let backing = try Backing(score: score, speed: 1, from: from)
            let performance = Performance(score: score, clock: SongClock(
                start: 0, beatsPerSecond: backing.beatsPerSecond, countIn: backing.countIn, outputDelay: 0, from: from))
            let detector = PitchDetector(sampleRate: Backing.format.sampleRate)
            let samples = backing.piano.floatChannelData![0]
            for start in stride(from: 0, to: Int(backing.piano.frameLength) - detector.window, by: 512) {
                let time = Double(start + detector.window / 2) / Backing.format.sampleRate
                performance.hear(detector.read(samples + start).midi, at: time)
            }
            let judged = performance.points.filter { $0.verdict != .notJudged }
            print("\(score.title) from beat \(Int(from)): piano heard as right \(judged.filter { $0.verdict == .onNote }.count) of \(judged.count) times")
        } catch {
            print("\(score.title): \(error)")
        }
    }

    /// Someone who slides into each note, with vibrato, and gets some notes wrong, fixing most of them.
    private static func sing(_ score: Score, until end: Double) -> Performance {
        let performance = Performance(score: score, clock: SongClock(
            start: 0, beatsPerSecond: score.tempo * 0.7 / 60, countIn: 4, outputDelay: 0))
        for time in stride(from: 0, to: end - 0.06, by: 0.0116) {
            let beat = performance.clock.beat(at: time)
            guard let note = score.note(at: beat), note.end - beat > 0.15 else { performance.hear(nil, at: time); continue }
            let into = (beat - note.start) / note.beats
            let slide = -2 * exp(-into * 25), wrong = note.id % 7 == 4 ? 1.1 : note.id % 11 == 5 ? -1.2 : note.id % 3 == 1 ? 1.3 * max(0, 1 - into * 1.4) : note.id % 3 == 2 ? -1.1 * max(0, 1 - into * 1.8) : 0
            performance.hear(Double(note.midi) + slide + wrong + 0.2 * sin(time * 34), at: time)
        }
        return performance
    }

    private static func save(_ coach: Coach, time: Double, _ dark: Bool, _ file: URL) {
        save(ContentView(coach: coach, frozenTime: time).frame(width: 1180, height: 620), dark, file)
    }

    private static func save(_ view: some View, _ dark: Bool, _ file: URL) {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now + 0.3)
        guard let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: picture)
        try? picture.representation(using: .png, properties: [:])?.write(to: file)
    }

    /// Made-up words and notes, to check sharps, flats, short notes and rests.
    private static let sample: String = {
        func note(_ step: String, _ alter: Int, _ octave: Int, _ length: Int, _ type: String, _ word: String, _ part: String = "single") -> String {
            "<note><pitch><step>\(step)</step><alter>\(alter)</alter><octave>\(octave)</octave></pitch><duration>\(length)</duration><type>\(type)</type><lyric><syllabic>\(part)</syllabic><text>\(word)</text></lyric></note>"
        }
        return """
        <score-partwise><part-list><score-part id="P1"><part-name>Voice</part-name></score-part></part-list><part id="P1">
        <measure number="1"><attributes><divisions>2</divisions><key><fifths>1</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time></attributes>
        \(note("G", 0, 4, 2, "quarter", "Hel", "begin"))\(note("A", 0, 4, 1, "eighth", "lo", "end"))\(note("B", -1, 4, 1, "eighth", "to"))\(note("F", 1, 4, 2, "quarter", "the"))
        <note><rest/><duration>2</duration><type>quarter</type></note></measure>
        <measure number="2">\(note("F", 0, 4, 2, "quarter", "bright"))\(note("G", 1, 4, 2, "quarter", "green"))<note><rest/><duration>1</duration><type>eighth</type></note>\(note("E", 0, 5, 1, "eighth", "kit", "begin"))\(note("C", 0, 4, 2, "quarter", "chen", "end"))</measure>
        </part></score-partwise>
        """
    }()
}
