import Foundation

/// Links real time to a place in the song.
public struct SongClock: Sendable {
    /// When the sound starts playing, in seconds.
    public var start: Double
    public var beatsPerSecond: Double
    /// Beats counted in before the song begins.
    public var countIn: Double
    /// How long the sound takes to leave the headphones.
    public var outputDelay: Double
    /// The beat the music starts from, after the count-in.
    public var from: Double

    public init(start: Double, beatsPerSecond: Double, countIn: Double, outputDelay: Double, from: Double = 0) {
        (self.start, self.beatsPerSecond, self.from) = (start, beatsPerSecond, from)
        (self.countIn, self.outputDelay) = (countIn, outputDelay)
    }

    /// The beat a listener hears at this moment.
    public func beat(at time: Double) -> Double {
        (time - start - outputDelay) * beatsPerSecond - countIn + from
    }
}

public enum Verdict: Sendable { case notJudged, onNote, tooLow, tooHigh }

/// One moment of singing.
public struct SungPoint: Sendable {
    public let beat: Double
    /// The note sung, moved next to the written octave.
    let voice: Double?
    /// Where to draw it on the staff, or nil when no note was heard.
    public let position: Double?
    public let verdict: Verdict
}

/// Moves the singer's octave next to the written one, so a low voice can sing a high tune.
///
/// It sticks with one octave until the singer has clearly moved, so the line doesn't leap about.
public struct OctaveFollower: Sendable {
    private var octaves: Int?
    private var farSince: Double?

    public init() {}

    public mutating func follow(_ sung: Double, target: Double, at time: Double) -> Double {
        let nearest = Int(((target - sung) / 12).rounded())
        let current = octaves ?? nearest
        octaves = current
        if abs(sung + Double(current * 12) - target) <= 8.5 {
            farSince = nil
        } else if let since = farSince {
            if time - since > 0.3 { octaves = nearest; farSince = nil }
        } else {
            farSince = time
        }
        return sung + Double(octaves! * 12)
    }
}

/// Collects what you sing during a song and judges it against the sheet music.
public final class Performance: @unchecked Sendable {
    /// Half a semitone either way counts as on the note.
    public static let tolerance = 0.5
    /// Nobody lands on a note instantly, so the start of each one isn't judged.
    public static let graceSeconds = 0.1
    /// How long the last note can carry on into the next one.
    static let lateSeconds = 0.25

    public let score: Score
    public let clock: SongClock

    private let lock = NSLock()
    private var sung: [SungPoint] = []
    /// What was sung further on in an earlier go, kept until this one is over.
    private var later: [SungPoint] = []
    private var now: SungPoint?
    private var isFinished = false
    private var octave = OctaveFollower()
    private var recent: [(time: Double, note: Int, error: Double)] = []

    /// Starting partway through a song carries on from `earlier`, and replaces whatever gets sung again.
    public init(score: Score, clock: SongClock, continuing earlier: Performance? = nil) {
        self.score = score
        self.clock = clock
        guard clock.from > 0, let points = earlier?.points else { return }
        sung = points.filter { $0.beat < clock.from }
        later = points.filter { $0.beat >= clock.from }
    }

    public var points: [SungPoint] { lock.withLock { sung } }
    /// The last thing heard in this go.
    public var latest: SungPoint? { lock.withLock { now } }

    /// Call this when the music stops.
    public func finish() {
        lock.withLock {
            guard !isFinished else { return }
            isFinished = true
            let end = max(sung.last?.beat ?? clock.from, clock.from)
            sung += later.filter { $0.beat > end }
        }
    }

    /// `time` is when the sound left the singer's mouth.
    public func hear(_ midi: Double?, at time: Double) {
        lock.withLock {
            guard !isFinished else { return }
            let beat = clock.beat(at: time)
            func add(_ point: SungPoint) {
                now = point
                // Leave out the count-in when carrying on from the middle.
                if clock.from == 0 || beat >= clock.from { sung.append(point) }
            }
            guard let midi else {
                add(SungPoint(beat: beat, voice: nil, position: nil, verdict: .notJudged))
                return
            }
            let note = score.note(at: beat)
            let guide = note ?? score.notes.first { $0.start > beat } ?? score.notes.last
            let voice = guide.map { octave.follow(midi, target: Double($0.midi), at: time) } ?? midi
            let position = Staff.position(midi: voice, target: note, fifths: score.fifths)
            add(SungPoint(beat: beat, voice: voice, position: position, verdict: judge(voice, note, beat, time)))
        }
    }

    private func judge(_ voice: Double, _ note: ScoreNote?, _ beat: Double, _ time: Double) -> Verdict {
        guard let note else { return .notJudged }
        recent.append((time, note.id, voice - Double(note.midi)))
        // Average a twentieth of a second, so the colour doesn't flicker. The line itself isn't smoothed.
        recent.removeAll { time - $0.time > 0.05 || $0.note != note.id }
        let secondsIn = (beat - note.start) / clock.beatsPerSecond
        guard note.isTiedFromPrevious || secondsIn >= Self.graceSeconds else { return .notJudged }
        let error = recent.map(\.error).reduce(0, +) / Double(recent.count)
        if abs(error) <= Self.tolerance { return .onNote }
        // Moving on from the last note a little late is about timing, not pitch.
        if note.id > 0, secondsIn < Self.lateSeconds, beat - note.start < note.beats * 0.6,
           abs(voice - Double(score.notes[note.id - 1].midi)) <= Self.tolerance { return .notJudged }
        return error < 0 ? .tooLow : .tooHigh
    }
}
