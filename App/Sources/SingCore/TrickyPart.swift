import Foundation

/// A short stretch of a song to practise on its own.
public struct TrickyPart: Equatable, Sendable {
    /// The start of the bar, so the count-in lines up with the beat.
    public var start: Double
    /// The first note to sing, which can come partway through that bar.
    public var firstNote: Double
    public var end: Double
    public var missed: Int
    public var notes: Int
}

extension Score {
    /// Where to start playing from to pick up the song at this beat: the start of a bar, and not partway through a word.
    public func startingPoint(near beat: Double) -> Double {
        let bars = [0] + barlines.filter { $0 > 0 && $0 < length - 0.001 }
        guard let here = bars.lastIndex(where: { $0 <= beat + 0.001 }) else { return 0 }
        func isClean(_ bar: Double) -> Bool {
            guard let next = notes.firstIndex(where: { $0.end > bar + 0.001 }), next > 0 else { return true }
            return notes[next].start > bar - 0.001 && !notes[next].isTiedFromPrevious && !notes[next - 1].wordContinues
        }
        return bars[max(0, here - 4)...here].last(where: isClean) ?? bars[here]
    }

    /// Just this part of the song, starting from beat 0.
    public func only(_ part: TrickyPart) -> Score {
        let kept = notes.filter { $0.start >= part.firstNote - 0.001 && $0.start < part.end - 0.001 }.map { note in
            var note = note
            note.beats = min(note.end, part.end) - note.start
            note.start -= part.start
            note.printedSign = nil
            return note
        }
        func isInside(_ beat: Double) -> Bool { beat >= part.start - 0.001 && beat < part.end - 0.001 }
        var result = Score(title: title, notes: kept,
                           rests: rests.filter { isInside($0.start) && $0.start >= part.firstNote }.map { ScoreRest(start: $0.start - part.start, beats: $0.beats, shape: $0.shape) },
                           barlines: barlines.filter { $0 > part.start + 0.001 && $0 <= part.end + 0.001 }.map { $0 - part.start },
                           length: part.end - part.start, beatsPerBar: beatsPerBar, tempo: tempo, fifths: fifths)
        result.pianoOnlyStartsNotes = pianoOnlyStartsNotes
        // The piano leads in from the start of the bar, but leaves out the end of the tune before.
        let before = notes.filter { $0.start < part.firstNote - 0.001 }
        result.piano = piano.filter { note in
            isInside(note.start) && !before.contains { $0.midi == note.midi && abs($0.start - note.start) < 0.05 }
        }.map { PianoNote(start: $0.start - part.start, beats: min($0.beats, part.end - $0.start), midi: $0.midi) }
        return result
    }

    /// The first few words, such as "Twinkle twinkle little…".
    public func firstWords(_ count: Int = 5) -> String? {
        let all = notes.compactMap { note in note.word.map { note.wordContinues ? $0 : $0 + " " } }.joined().split(separator: " ")
        guard !all.isEmpty else { return nil }
        let text = all.prefix(count).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
        return all.count > count ? text + "…" : text
    }
}

extension Performance {
    /// How one note went. Tied notes count as one.
    struct Result {
        var notes: ClosedRange<Int>, start: Double, end: Double
        /// The app was listening up to the end of the note.
        var isDone = false
        var wasSung = false, judged = 0, right = 0
        /// How long the singer has been right so far.
        var rightBeats = 0.0
        /// How often the singer was too high or too low.
        var high = 0, low = 0
        /// When it's certain how the note went. Quick notes get a moment longer.
        var decided: Double
        /// A quick note that was right, but sung a little late.
        var isShiftedHit = false
        /// How much of the note has to be right: half, or less for a short one.
        var needed = 0.5
        /// Right for enough of the time it was sung.
        var isHit: Bool { wasSung && (Double(right) >= Double(judged) * needed || isShiftedHit) }
        /// Right for enough of the whole note already, so it's a hit whatever comes next.
        var isSureHit: Bool { rightBeats >= (end - start) * needed || isShiftedHit }
    }

    /// Notes shorter than `shortSeconds` only have to be right for this much of the time.
    static let shortSeconds = 1.0, shortNeeded = 0.4
    /// Notes shorter than this, in seconds, are over before a singer can settle on them.
    static let quickSeconds = 0.45
    /// How late a quick note can be sung, in seconds, and how far off it can be, in semitones. The voice is still sliding
    /// for most of it, so this is a little wider than usual. The notes next door are a whole semitone away.
    static let quickShifts = [0, 0.03, 0.06, 0.09], quickTolerance = 0.7

    /// Looks for a quick note a little after its written place, because a few hundredths of a second
    /// is a big part of it. The singer still has to be right for enough of the time.
    private func isShiftedHit(_ result: Result, _ points: [SungPoint]) -> Bool {
        let length = result.end - result.start, midi = Double(score.notes[result.notes.lowerBound].midi)
        guard let last = points.last?.beat else { return false }
        func index(_ beat: Double) -> Int {
            var low = 0, high = points.count
            while low < high {
                let middle = (low + high) / 2
                if points[middle].beat < beat { low = middle + 1 } else { high = middle }
            }
            return low
        }
        return Self.quickShifts.contains { shift in
            let start = result.start + shift * clock.beatsPerSecond, end = start + length
            guard last >= end else { return false }
            var sung = 0, right = 0, rightBeats = 0.0
            for i in index(start)..<index(end) {
                guard let voice = points[i].voice else { continue }
                sung += 1
                guard abs(voice - midi) <= Self.quickTolerance else { continue }
                right += 1
                if i > 0 { rightBeats += min(points[i].beat - points[i - 1].beat, 0.1) }
            }
            return Double(right) >= Double(sung) * result.needed && rightBeats * 4 >= length
        }
    }

    var results: [Result] {
        let points = points, late = Self.quickShifts.max()! * clock.beatsPerSecond
        var results = score.notes.reduce(into: [Result]()) { all, note in
            if note.isTiedFromPrevious, let last = all.last {
                all[all.count - 1].notes = last.notes.lowerBound...note.id
                (all[all.count - 1].end, all[all.count - 1].decided) = (note.end, note.end)
            } else {
                all.append(Result(notes: note.id...note.id, start: note.start, end: note.end, decided: note.end))
            }
        }
        for i in results.indices where (results[i].end - results[i].start) / clock.beatsPerSecond < Self.shortSeconds - 0.001 {
            results[i].needed = Self.shortNeeded
        }
        var i = 0, previous = -Double.infinity
        for point in points {
            defer { previous = point.beat }
            while i < results.count, results[i].end <= point.beat { i += 1 }
            guard i < results.count else { break }
            guard point.beat >= results[i].start else { continue }
            if results[i].end - point.beat < (results[i].end - results[i].start) * 0.2 { results[i].isDone = true }
            guard point.position != nil else { continue }
            results[i].wasSung = true
            // Leave out the end, where the voice is often on its way to the next note.
            if let voice = point.voice, point.beat - results[i].start < (results[i].end - results[i].start) * 0.75 {
                let error = voice - Double(score.notes[results[i].notes.lowerBound].midi)
                if error > Self.tolerance { results[i].high += 1 } else if error < -Self.tolerance { results[i].low += 1 }
            }
            if point.verdict != .notJudged { results[i].judged += 1 }
            if point.verdict == .onNote {
                results[i].right += 1
                // A gap means the music stopped, so don't count it.
                let step = point.beat - previous
                if step < 0.1 { results[i].rightBeats += step }
            }
        }
        for i in results.indices where (results[i].end - results[i].start) / clock.beatsPerSecond < Self.quickSeconds {
            results[i].decided += late
            if results[i].isDone, !results[i].isSureHit { results[i].isShiftedHit = isShiftedHit(results[i], points) }
        }
        return results
    }

    /// How late the singer usually is, in seconds: the shift that makes the most of the singing right.
    var usualLateness: Double {
        let points = points.filter { $0.voice != nil }
        func right(_ late: Double) -> Int {
            points.filter { point in
                score.note(at: point.beat - late * clock.beatsPerSecond).map { abs(point.voice! - Double($0.midi)) <= Self.tolerance } ?? false
            }.count
        }
        return (-10...15).map { Double($0) * 0.02 }.map { ($0, right($0)) }.max { $0.1 < $1.1 }?.0 ?? 0
    }

    /// The line on screen as text, one moment per row: the beat, then the note sung. It's only numbers, not sound.
    public var line: String {
        points.map { String(format: "%.4f,%@", $0.beat, $0.voice.map { String(format: "%.2f", $0) } ?? "") }.joined(separator: "\n")
    }

    /// For the log, when something seems wrong: how the notes went, without any sound.
    public var summary: String {
        let done = results.filter(\.isDone)
        let quick = done.filter { ($0.end - $0.start) / clock.beatsPerSecond < Self.quickSeconds }
        return "\(done.count) notes: \(done.filter(\.isHit).count) hit, \(done.filter { $0.wasSung && !$0.isHit }.count) off, \(done.filter { !$0.wasSung }.count) not heard; quick notes: \(quick.filter(\.isHit).count) hit of \(quick.count); usually \(Int((usualLateness * 1000).rounded())) ms late"
    }

    /// The notes to turn green, as soon as each one is certain.
    public func hitNotes(before beat: Double) -> Set<Int> {
        Set(results.filter { $0.isSureHit || ($0.isDone && $0.isHit && $0.decided <= beat) }.flatMap(\.notes))
    }

    /// The notes to highlight: skipped, or not right for long enough.
    func missedNotes(before beat: Double) -> Set<Int> { Set(misses(before: beat).keys) }

    /// The same notes, with which way each one was off. Skipped notes are `notJudged`.
    public func misses(before beat: Double) -> [Int: Verdict] {
        var misses: [Int: Verdict] = [:]
        for result in results where result.isDone && !result.isHit && result.decided <= beat {
            for id in result.notes { misses[id] = result.high > result.low ? .tooHigh : result.low > result.high ? .tooLow : .notJudged }
        }
        return misses
    }

    /// How far off a note can be, in semitones, and still count.
    public static func range(_ note: ScoreNote, beatsPerSecond: Double) -> Double {
        note.beats / beatsPerSecond < quickSeconds && !note.isTiedFromPrevious ? quickTolerance : tolerance
    }

    /// Notes hit so far, out of the notes that have gone by.
    public var tally: (right: Int, of: Int) {
        let done = results.filter(\.isDone)
        return (done.filter(\.isHit).count, done.count)
    }

    /// Notes hit, or nil if the singer stopped before the end or didn't sing.
    public var notesHit: Int? {
        let results = results
        guard results.allSatisfy(\.isDone), results.contains(where: \.wasSung) else { return nil }
        return results.filter(\.isHit).count
    }

    /// The 10 to 15 seconds with the most missed notes, or nil if there weren't any.
    public func trickyPart(seconds: ClosedRange<Double> = 10...15) -> TrickyPart? {
        let results = results
        guard let first = score.notes.first?.start, !results.isEmpty else { return nil }

        // It sounds best to start and stop between phrases, then between bars, and never in the middle of a word.
        // Phrases end with a rest or a long note.
        let average = results.map { $0.end - $0.start }.reduce(0, +) / Double(results.count)
        var cuts: [(beat: Double, quality: Double)] = [(first, 1)]
        var previous: (start: Double, end: Double, continues: Bool)?
        for note in score.notes {
            if note.isTiedFromPrevious { previous?.end = note.end; continue }
            if let previous, !previous.continues {
                let isPhrase = note.start - previous.end > 0.2 || previous.end - previous.start >= average * 1.7
                let isBar = score.barlines.contains { abs($0 - note.start) < 0.001 }
                cuts.append((note.start, isPhrase ? 1 : isBar ? 0.75 : 0.5))
            }
            previous = (note.start, note.end, note.wordContinues)
        }

        var best: (score: Double, part: TrickyPart)?
        for cut in cuts {
            let bar = score.barlines.last { $0 <= cut.beat + 0.001 } ?? 0
            for end in cuts + [(score.length, 1)] where end.beat > cut.beat {
                let isWholeSong = cut.beat == first && end.beat == score.length
                guard !isWholeSong, seconds.contains(((end.beat - bar) / clock.beatsPerSecond * 1000).rounded() / 1000) else { continue }
                let inside = results.filter { $0.start >= cut.beat - 0.001 && $0.start < end.beat - 0.001 }
                let missed = inside.filter { !$0.isHit }.count
                guard inside.allSatisfy(\.isDone) else { continue }
                // Skip places where the singer was mostly silent, such as a pause for a drink.
                guard missed > 0, inside.filter(\.wasSung).count * 2 >= inside.count else { continue }
                // With equal misses, the shorter part has more of them for its size.
                let worth = Double(missed) * min(cut.quality, end.quality) + 0.1 * Double(missed) / Double(inside.count)
                if worth > best?.score ?? 0 {
                    best = (worth, TrickyPart(start: bar, firstNote: cut.beat, end: end.beat, missed: missed, notes: inside.count))
                }
            }
        }
        return best?.part
    }
}
