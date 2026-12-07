import Foundation

public enum NoteShape: Sendable { case whole, half, quarter, eighth, sixteenth }

public struct ScoreNote: Identifiable, Equatable, Sendable {
    public var id = 0
    /// When the note starts and how long it lasts, in quarter-note beats.
    public var start: Double
    public var beats: Double
    /// 0 is C, 1 is D, up to 6 for B.
    public var step: Int
    public var octave: Int
    /// 1 for a sharp, -1 for a flat.
    public var alter = 0
    public var shape = NoteShape.quarter
    public var dots = 0
    public var isTiedFromPrevious = false
    public var word: String?
    /// True when the word carries on into the next note, as in "gol-den".
    public var wordContinues = false
    /// The sign printed in front of the note, if it needs one.
    public internal(set) var printedSign: String?

    public init(start: Double, beats: Double, step: Int, octave: Int, alter: Int = 0) {
        (self.start, self.beats, self.step, self.octave, self.alter) = (start, beats, step, octave, alter)
    }

    public var end: Double { start + beats }
    public var midi: Int { Staff.midi(position: staffPosition, alter: alter) }
    /// Lines and spaces counted upwards. Middle C is 28 and the staff's middle line is 34.
    public var staffPosition: Int { octave * 7 + step }

    /// "Do" is always the real note C.
    public var name: String {
        ["do", "re", "mi", "fa", "so", "la", "ti"][step] + (Staff.sign(alter) ?? "")
    }
}

public struct ScoreRest: Equatable, Sendable {
    public var start: Double
    public var beats: Double
    public var shape: NoteShape
}

/// A note for the piano, not the singer.
public struct PianoNote: Equatable, Sendable {
    public var start: Double
    public var beats: Double
    public var midi: Int

    public init(start: Double, beats: Double, midi: Int) { (self.start, self.beats, self.midi) = (start, beats, midi) }
}

public struct Score: Sendable {
    public var title: String
    public private(set) var notes: [ScoreNote]
    public var rests: [ScoreRest]
    public var barlines: [Double]
    public var length: Double
    public var beatsPerBar: Double
    /// Quarter notes per minute at full speed.
    public var tempo: Double
    /// Sharps (or, if negative, flats) at the start of each line.
    public var fifths: Int
    /// When true, the piano gives the note and then stops, so you hold it alone.
    public var pianoOnlyStartsNotes = false

    /// What the piano plays, when that's more than the tune.
    public var piano: [PianoNote] = []

    public var hasWords: Bool { notes.contains { $0.word != nil } }

    public init(title: String, notes: [ScoreNote], rests: [ScoreRest] = [], barlines: [Double], length: Double,
                beatsPerBar: Double = 4, tempo: Double = 100, fifths: Int = 0) {
        (self.title, self.rests, self.barlines, self.length) = (title, rests, barlines, length)
        (self.beatsPerBar, self.tempo, self.fifths) = (beatsPerBar, tempo, fifths)
        self.notes = notes.sorted { $0.start < $1.start }

        // A sharp or flat lasts until the end of its bar, so only print a sign when something changes.
        var inForce: [Int: Int] = [:], bar = 0
        for i in self.notes.indices {
            self.notes[i].id = i
            let note = self.notes[i]
            while bar < barlines.count, barlines[bar] <= note.start + 0.001 { bar += 1; inForce = [:] }
            let expected = inForce[note.staffPosition] ?? Staff.keyAlter(step: note.step, fifths: fifths)
            if note.alter != expected, !note.isTiedFromPrevious {
                self.notes[i].printedSign = Staff.sign(note.alter) ?? "♮"
                inForce[note.staffPosition] = note.alter
            }
        }
    }

    /// MIDI files have no words, so use another copy of the song wherever the notes match.
    public mutating func borrowWords(from others: [Score]) {
        guard !hasWords else { return }
        func matches(_ other: Score) -> [(ScoreNote, ScoreNote)] {
            notes.compactMap { note in other.notes.first { abs($0.start - note.start) < 0.1 && $0.midi == note.midi }.map { (note, $0) } }
        }
        let best = others.filter(\.hasWords).map(matches).max { $0.count < $1.count } ?? []
        guard best.count * 2 > notes.count else { return }
        for (mine, theirs) in best { (notes[mine.id].word, notes[mine.id].wordContinues) = (theirs.word, theirs.wordContinues) }
    }

    /// The words as text, with a hyphen wherever a word is split between notes.
    public var words: String {
        notes.compactMap { note in note.word.map { note.wordContinues ? $0 + "-" : $0 + " " } }.joined().trimmingCharacters(in: .whitespaces)
    }

    /// How many syllables the song has room for. A tied note carries on the one before it.
    public var syllableCount: Int { notes.filter { !$0.isTiedFromPrevious }.count }

    /// Splits text into one syllable per note. It understands the way sheet music is printed, as in "gol - den ____".
    public static func syllables(_ text: String) -> [(word: String, continues: Bool)] {
        text.replacingOccurrences(of: "[–—‐‑]", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "\\s*-[\\s-]*", with: "- ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .compactMap { part in
                let word = part.hasSuffix("-") ? String(part.dropLast()) : String(part)
                return word.isEmpty ? nil : (word, part.hasSuffix("-"))
            }
    }

    public mutating func setWords(_ text: String) {
        var left = Self.syllables(text)[...]
        for i in notes.indices {
            let next = notes[i].isTiedFromPrevious ? nil : left.popFirst()
            (notes[i].word, notes[i].wordContinues) = (next?.word, next?.continues ?? false)
        }
    }

    public func note(at beat: Double) -> ScoreNote? {
        notes.first { $0.start <= beat && beat < $0.end }
    }
}

public enum Staff {
    static func midi(position: Int, alter: Int) -> Int {
        let octave = Int((Double(position) / 7).rounded(.down))
        return 12 * (octave + 1) + [0, 2, 4, 5, 7, 9, 11][position - octave * 7] + alter
    }

    static func sign(_ alter: Int) -> String? {
        switch alter {
        case 0: nil
        case 1: "♯"
        case -1: "♭"
        default: String(repeating: alter > 0 ? "♯" : "♭", count: abs(alter))
        }
    }

    public static func keyAlter(step: Int, fifths: Int) -> Int {
        let sharpOrder = [3, 0, 4, 1, 5, 2, 6]
        if fifths > 0 { return sharpOrder.prefix(fifths).contains(step) ? 1 : 0 }
        return sharpOrder.reversed().prefix(-fifths).contains(step) ? -1 : 0
    }

    /// Where a sung note belongs on the staff.
    ///
    /// F and F♯ are printed in the same spot, so this can't go by pitch alone. The target note's spot stands
    /// for the target itself: when the music says F♯, only a true F♯ lands on the note.
    public static func position(midi sung: Double, target: ScoreNote?, fifths: Int = 0) -> Double {
        func pitch(_ position: Int) -> Double {
            if let target, position == target.staffPosition { return Double(target.midi) }
            let step = ((position % 7) + 7) % 7
            return Double(midi(position: position, alter: keyAlter(step: step, fifths: fifths)))
        }
        var below = Int(((sung / 12 - 1) * 7).rounded(.down))
        while pitch(below) > sung { below -= 1 }
        while pitch(below + 1) <= sung { below += 1 }
        return Double(below) + (sung - pitch(below)) / (pitch(below + 1) - pitch(below))
    }
}
