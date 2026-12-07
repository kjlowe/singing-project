import AudioToolbox
import Foundation

/// Reads a song from a MIDI file. The piano plays every note in it, and the singer sings the tune.
public enum MIDISong {
    private struct Track { var name = "", notes: [PianoNote] = [], chords = 0 }

    public static func load(_ url: URL) throws -> MusicXML.Result {
        var made: MusicSequence?
        guard NewMusicSequence(&made) == noErr, let sequence = made else { throw MusicXML.Failure("The Mac's music reader didn't respond.") }
        defer { DisposeMusicSequence(sequence) }
        guard MusicSequenceFileLoad(sequence, url as CFURL, .midiType, []) == noErr
        else { throw MusicXML.Failure("This isn't a MIDI file the app can read.") }

        var tempos: [Double] = [], fifths = 0, beatsPerBar = 4.0, hasMeter = false
        func readMeta(_ kind: UInt8, _ data: [UInt8], at beat: Double, _ track: inout Track) {
            switch kind {
            case 0x03: track.name = String(decoding: data, as: UTF8.self).lowercased()
            case 0x58 where data.count >= 2 && !hasMeter && data[1] < 7 && data[0] > 0:
                beatsPerBar = Double(data[0]) * 4 / Double(1 << data[1])
                hasMeter = true
            case 0x59 where data.count >= 1 && beat == 0: fifths = min(max(Int(Int8(bitPattern: data[0])), -7), 7)
            default: break
            }
        }

        var tracks: [Track] = [], count: UInt32 = 0
        MusicSequenceGetTrackCount(sequence, &count)
        var all = (0..<count).compactMap { index -> MusicTrack? in
            var track: MusicTrack?
            MusicSequenceGetIndTrack(sequence, index, &track)
            return track
        }
        var tempoTrack: MusicTrack?
        MusicSequenceGetTempoTrack(sequence, &tempoTrack)
        if let tempoTrack { all.insert(tempoTrack, at: 0) }
        for source in all {
            var track = Track()
            forEachEvent(in: source) { beat, type, data in
                switch type {
                case kMusicEventType_ExtendedTempo: tempos.append(data.load(as: ExtendedTempoEvent.self).bpm)
                case kMusicEventType_Meta:
                    let length = Int(data.load(fromByteOffset: 4, as: UInt32.self))
                    readMeta(data.load(as: UInt8.self), Array(UnsafeRawBufferPointer(start: data + 8, count: length)), at: beat, &track)
                case kMusicEventType_MIDINoteMessage:
                    let note = data.load(as: MIDINoteMessage.self)
                    // Channel 10 (counted from 0 here) is for drums.
                    if note.channel != 9, note.velocity > 0 {
                        track.notes.append(PianoNote(start: beat, beats: max(Double(note.duration), 0.05), midi: Int(note.note)))
                    }
                default: break
                }
            }
            if !track.notes.isEmpty { tracks.append(track) }
        }

        // The tune is usually labelled. Otherwise, take the highest part that is mostly one note at a time.
        func tuneScore(_ track: Track) -> Double {
            let isLabelled = ["voc", "voice", "melod", "sing", "lead"].contains { track.name.contains($0) }
            let single = Double(Set(track.notes.map(\.start)).count) / Double(track.notes.count)
            let average = Double(track.notes.map(\.midi).reduce(0, +)) / Double(track.notes.count)
            return (isLabelled ? 1000 : 0) + (single > 0.9 ? 200 : 0) + average
        }
        guard let tune = tracks.max(by: { tuneScore($0) < tuneScore($1) }) else { throw MusicXML.Failure("This MIDI file has no notes in it.") }

        let everything = tracks.flatMap(\.notes)
        let end = everything.map { $0.start + $0.beats }.max() ?? 0
        let bars = max((end / beatsPerBar - 0.05).rounded(.up), 1)
        var score = Score(title: url.deletingPathExtension().lastPathComponent + " (MIDI)", notes: singable(tune.notes, fifths: fifths),
                          barlines: (1...Int(bars)).map { Double($0) * beatsPerBar }, length: bars * beatsPerBar,
                          beatsPerBar: beatsPerBar, tempo: min(max(tempos.first ?? 120, 30), 240), fifths: fifths)
        score.piano = oneKeyEach(everything)
        let warnings = Set(tempos.map { $0.rounded() }).count > 1 ? ["This song changes speed. The app plays it all at its starting speed."] : []
        return MusicXML.Result(score: score, warnings: warnings)
    }

    private static func forEachEvent(in track: MusicTrack, _ body: (Double, MusicEventType, UnsafeRawPointer) -> Void) {
        var made: MusicEventIterator?
        guard NewMusicEventIterator(track, &made) == noErr, let iterator = made else { return }
        defer { DisposeMusicEventIterator(iterator) }
        var hasEvent: DarwinBoolean = false
        MusicEventIteratorHasCurrentEvent(iterator, &hasEvent)
        while hasEvent.boolValue {
            var beat = 0.0, type: MusicEventType = 0, data: UnsafeRawPointer?, size: UInt32 = 0
            MusicEventIteratorGetEventInfo(iterator, &beat, &type, &data, &size)
            if let data { body(beat, type, data) }
            MusicEventIteratorNextEvent(iterator)
            MusicEventIteratorHasCurrentEvent(iterator, &hasEvent)
        }
    }

    /// One note at a time, taking the top note of any chord.
    private static func singable(_ notes: [PianoNote], fifths: Int) -> [ScoreNote] {
        var tune: [PianoNote] = []
        for note in notes.sorted(by: { ($0.start, -$0.midi) < ($1.start, -$1.midi) }) {
            if let last = tune.last {
                if note.start - last.start < 0.05 { continue }
                tune[tune.count - 1].beats = min(last.beats, note.start - last.start)
            }
            tune.append(note)
        }
        let sharps = [(0, 0), (0, 1), (1, 0), (1, 1), (2, 0), (3, 0), (3, 1), (4, 0), (4, 1), (5, 0), (5, 1), (6, 0)]
        let flats = [(0, 0), (1, -1), (1, 0), (2, -1), (2, 0), (3, 0), (4, -1), (4, 0), (5, -1), (5, 0), (6, -1), (6, 0)]
        let shapes: [(Double, NoteShape, Int)] = [(4, .whole, 0), (3, .half, 1), (2, .half, 0), (1.5, .quarter, 1), (1, .quarter, 0),
                                                  (0.75, .eighth, 1), (0.5, .eighth, 0), (0.25, .sixteenth, 0)]
        return tune.map { note in
            let key = note.midi % 12
            // Outside keys with many sharps, the note below "ti" is normally written as ti♭.
            let (step, alter) = fifths < 0 || (key == 10 && fifths < 5) ? flats[key] : sharps[key]
            var written = ScoreNote(start: note.start, beats: note.beats, step: step, octave: note.midi / 12 - 1, alter: alter)
            // Played notes are often cut a little short, so pick the nearest written length.
            let nearest = shapes.min { abs(log($0.0 / note.beats)) < abs(log($1.0 / note.beats)) }!
            (written.shape, written.dots) = (nearest.1, nearest.2)
            return written
        }
    }

    /// A piano has one key for each note, so when two parts share a key, the later one takes over.
    static func oneKeyEach(_ notes: [PianoNote]) -> [PianoNote] {
        var result: [PianoNote] = [], latest: [Int: Int] = [:]
        for note in notes.sorted(by: { ($0.start, $0.beats) < ($1.start, $1.beats) }) {
            if let index = latest[note.midi], result[index].start + result[index].beats > note.start {
                if note.start - result[index].start < 0.02 {
                    result[index].beats = max(result[index].beats, note.beats)
                    continue
                }
                result[index].beats = note.start - result[index].start
            }
            result.append(note)
            latest[note.midi] = result.count - 1
        }
        return result
    }
}
