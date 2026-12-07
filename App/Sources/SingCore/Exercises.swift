import Foundation

/// The music that comes with the app. Songs under copyright are loaded from your own files instead.
public enum Exercises {
    public static let all = [holdOneNote, scale, twinkle]

    /// One note, held alone, to see how the line follows your voice.
    public static let holdOneNote: Score = {
        var notes: [ScoreNote] = [], rests: [ScoreRest] = []
        for round in 0..<4 {
            let start = Double(round * 12)
            for half in 0..<2 {
                var note = ScoreNote(start: start + Double(half * 4), beats: 4, step: 4, octave: 4)
                note.shape = .whole
                note.isTiedFromPrevious = half == 1
                notes.append(note)
            }
            rests.append(ScoreRest(start: start + 8, beats: 4, shape: .whole))
        }
        var score = Score(title: "Hold one note", notes: notes, rests: rests,
                          barlines: (1...12).map { Double($0 * 4) }, length: 48, tempo: 100)
        score.pianoOnlyStartsNotes = true
        return score
    }()

    /// Up and down, two beats a note.
    public static let scale = tune("Do-re-mi scale", tempo: 100, [0, 1, 2, 3, 4, 5, 6, 7, 7, 6, 5, 4, 3, 2, 1, 0].map { ($0, 2) })

    /// The traditional tune, sung with note names.
    public static let twinkle: Score = {
        let opening: [(Int, Double)] = [(0, 1), (0, 1), (4, 1), (4, 1), (5, 1), (5, 1), (4, 2),
                                        (3, 1), (3, 1), (2, 1), (2, 1), (1, 1), (1, 1), (0, 2)]
        let middle: [(Int, Double)] = [(4, 1), (4, 1), (3, 1), (3, 1), (2, 1), (2, 1), (1, 2)]
        return tune("Twinkle Twinkle (do-re-mi)", tempo: 100, opening + middle + middle + opening)
    }()

    /// Builds a tune from white notes counted up from middle C.
    private static func tune(_ title: String, tempo: Double, _ steps: [(Int, Double)]) -> Score {
        var beat = 0.0
        let notes = steps.map { step, beats in
            var note = ScoreNote(start: beat, beats: beats, step: step % 7, octave: 4 + step / 7)
            note.shape = beats == 2 ? .half : .quarter
            beat += beats
            return note
        }
        return Score(title: title, notes: notes, barlines: Array(stride(from: 4, through: beat, by: 4)),
                     length: beat, tempo: tempo)
    }
}
