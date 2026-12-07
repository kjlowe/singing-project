import SingCore
import SwiftUI

/// The moving sheet music, with the singer's line drawn on it.
struct StaffView: View {
    let score: Score
    /// The beat under the "now" line.
    let beat: Double
    let points: [SungPoint]
    /// The notes to highlight as missed, and which way each one was off.
    var missed: [Int: Verdict] = [:]
    /// The notes to turn green.
    var hit: Set<Int> = []
    /// Where the singer is at this moment, if they're singing.
    let live: Double?
    var speed = 1.0
    /// The note the singer clicked, to show its name.
    var named: Int?

    var body: some View {
        Canvas { context, size in
            let drawing = Drawing(context: context, layout: Layout(score, size), score: score, beat: beat, missed: missed, hit: hit, speed: speed)
            drawing.draw(points: points, live: live)
            if let named, score.notes.indices.contains(named) { drawing.drawName(score.notes[named]) }
        }
        .accessibilityLabel("Sheet music for \(score.title)")
    }

    /// The note at this place on the screen, or nil for a rest or the clef. Clicking its word works too.
    static func note(at place: CGPoint, score: Score, beat: Double, in size: CGSize) -> Int? {
        let layout = Layout(score, size)
        guard place.x > layout.musicStart else { return nil }
        // Notes are drawn from their start, so be a little generous on the left.
        let clicked = beat + Double((place.x - layout.nowX) / layout.beatWidth)
        return score.note(at: clicked)?.id ?? score.note(at: clicked + Double(8 / layout.beatWidth))?.id
    }

    static func beatWidth(_ score: Score, in size: CGSize) -> CGFloat { Layout(score, size).beatWidth }
}

/// Where everything goes.
private struct Layout {
    let size: CGSize
    let space: CGFloat // between two staff lines
    let middle: CGFloat // the y of the staff's middle line
    let beatWidth: CGFloat
    let nowX: CGFloat
    let musicStart: CGFloat // where the clef and key end
    let namesY: CGFloat

    init(_ score: Score, _ size: CGSize) {
        self.size = size
        // Leave room to sing a few notes above and below the tune.
        let positions = score.notes.map(\.staffPosition)
        let top = Double(max(positions.max() ?? 38, 38) + 4), bottom = Double(min(positions.min() ?? 28, 28) - 3)
        let words: CGFloat = 48
        // Big enough to see small misses, but not so big that short notes overlap.
        let shortest = max(score.notes.map(\.beats).min() ?? 1, 0.25)
        space = min(44, 133 * shortest, (size.height - words) / (top - bottom) * 2)
        beatWidth = min(max(space * 2.2 / shortest, 96), 200)
        middle = (size.height - words - space * (top - bottom) / 2) / 2 + space * (top - 34) / 2
        namesY = size.height - words + 18
        musicStart = space * (3.2 + CGFloat(abs(score.fifths)) * 0.9)
        nowX = max(size.width * 0.3, musicStart + 90)
    }
}

private struct Drawing {
    let context: GraphicsContext
    let layout: Layout
    let score: Score
    let beat: Double
    let missed: [Int: Verdict], hit: Set<Int>
    let speed: Double

    private var size: CGSize { layout.size }
    private var space: CGFloat { layout.space }
    private var middle: CGFloat { layout.middle }
    private var beatWidth: CGFloat { layout.beatWidth }
    private var nowX: CGFloat { layout.nowX }
    private var musicStart: CGFloat { layout.musicStart }
    private var namesY: CGFloat { layout.namesY }

    func x(_ at: Double) -> CGFloat { nowX + CGFloat(at - beat) * beatWidth }
    func y(_ position: Double) -> CGFloat { middle - CGFloat(position - 34) * space / 2 }
    func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) -> Path {
        Path { $0.move(to: CGPoint(x: x1, y: y1)); $0.addLine(to: CGPoint(x: x2, y: y2)) }
    }

    func draw(points: [SungPoint], live: Double?) {
        for position in stride(from: 30.0, through: 38, by: 2) {
            context.stroke(line(0, y(position), size.width, y(position)), with: .color(.primary.opacity(0.45)), lineWidth: 1)
        }

        // Everything that moves stops before it reaches the clef.
        context.drawLayer { moving in
            moving.clip(to: Path(CGRect(x: musicStart, y: 0, width: size.width, height: size.height)))
            let music = Drawing(context: moving, layout: layout, score: score, beat: beat, missed: missed, hit: hit, speed: speed)
            for bar in score.barlines + [0] where isVisible(bar, bar) {
                // Leave room for a sharp or flat in front of the next note.
                let hasSign = score.notes.contains { abs($0.start - bar) < 0.001 && $0.printedSign != nil }
                let barX = x(bar) - (hasSign ? space : 8)
                moving.stroke(music.line(barX, y(38), barX, y(30)), with: .color(.primary.opacity(0.45)), lineWidth: 1)
            }
            music.drawMissed()
            for note in score.notes where isVisible(note.start, note.end) { music.drawNote(note) }
            for rest in score.rests where isVisible(rest.start, rest.start + rest.beats) { music.drawRest(rest) }
            music.drawWords()
            music.drawSinging(points)
        }

        drawClef()
        context.stroke(line(nowX, 6, nowX, namesY - 18), with: .color(.accentColor.opacity(0.7)),
                       style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
        if let live { drawLive(live) }
    }

    private func isVisible(_ from: Double, _ to: Double) -> Bool { x(to) > musicStart - 60 && x(from) < size.width + 60 }

    private func drawClef() {
        // The clef curls around the G line, which is the second from the bottom.
        let clef = context.resolve(Text(verbatim: "\u{1D11E}").font(.custom("Apple Symbols", fixedSize: space * 5.6)))
        let box = clef.measure(in: CGSize(width: 500, height: 500))
        let baseline = clef.firstBaseline(in: box)
        context.draw(clef, at: CGPoint(x: space * 0.4, y: y(32) - baseline + space * Self.clefDrop), anchor: .topLeading)

        let places = score.fifths > 0 ? [38, 35, 39, 36, 33, 37, 34] : [34, 37, 33, 36, 32, 35, 31]
        for (i, position) in places.prefix(abs(score.fifths)).enumerated() {
            drawSign(score.fifths > 0 ? "♯" : "♭", x: space * (3.3 + CGFloat(i) * 0.9), position: position)
        }
    }

    /// How far the clef's baseline sits below the G line.
    private static let clefDrop: CGFloat = 1.0

    private func drawSign(_ sign: String, x: CGFloat, position: Int) {
        let lift = sign.hasPrefix("♭") ? space * 0.35 : 0
        context.draw(Text(sign).font(.system(size: space * 1.7)), at: CGPoint(x: x, y: y(Double(position)) - lift))
    }

    // MARK: Notes

    /// A pink band with a cross at the top, behind each missed note and its word.
    private func drawMissed() {
        for note in score.notes where isVisible(note.start, note.end) {
            guard let way = missed[note.id] else { continue }
            let left = x(note.start) - 4, right = x(note.end) - 4
            context.fill(Path(CGRect(x: left, y: 0, width: right - left - (score.notes.indices.contains(note.id + 1) && score.notes[note.id + 1].isTiedFromPrevious ? 0 : 3), height: size.height - 4)), with: .color(.red.opacity(0.14)))
            guard !note.isTiedFromPrevious else { continue }
            context.draw(Text("✕").font(.system(size: 20, weight: .heavy)).foregroundStyle(.red), at: CGPoint(x: x(note.start) + space * 0.65, y: 16))
            if way != .notJudged {
                context.draw(Text(way == .tooHigh ? "too high" : "too low").font(.system(size: 14, weight: .semibold)).foregroundStyle(.red), at: CGPoint(x: left + 8, y: 36), anchor: .leading)
            }
        }
    }

    private func drawNote(_ note: ScoreNote) {
        let isNow = note.start <= beat && beat < note.end
        let isHit = hit.contains(note.id), colour: Color = isHit ? .green : .primary
        let headWidth = space * (note.shape == .whole ? 1.6 : 1.3), headX = x(note.start) + headWidth / 2
        let noteY = y(Double(note.staffPosition))

        // The bar shows how long to hold the note. Its height is the range that counts as on the note.
        func edge(_ miss: Double) -> CGFloat { y(Staff.position(midi: Double(note.midi) + miss, target: note, fifths: score.fifths)) }
        let range = Performance.range(note, beatsPerSecond: score.tempo * speed / 60)
        let top = edge(range), bottom = edge(-range)
        let bar = CGRect(x: x(note.start), y: top, width: x(note.end) - x(note.start) - 4, height: bottom - top)
        for ledger in stride(from: 28, through: note.staffPosition, by: -2) {
            context.stroke(line(headX - headWidth * 0.85, y(Double(ledger)), headX + headWidth * 0.85, y(Double(ledger))), with: .color(.primary), lineWidth: 1.3)
        }
        for ledger in stride(from: 40, through: note.staffPosition, by: 2) {
            context.stroke(line(headX - headWidth * 0.85, y(Double(ledger)), headX + headWidth * 0.85, y(Double(ledger))), with: .color(.primary), lineWidth: 1.3)
        }

        // The round part covers more than the range that counts, so keep it faint until the note is hit. The bar is the target.
        let head = colour.opacity(isHit ? 0.55 : 0.25)
        let tilt = CGAffineTransform(translationX: headX, y: noteY).rotated(by: note.shape == .whole ? 0 : -0.35)
        let oval = Path(ellipseIn: CGRect(x: -headWidth / 2, y: -space * 0.43, width: headWidth, height: space * 0.86)).applying(tilt)
        if note.shape == .whole || note.shape == .half {
            context.stroke(oval, with: .color(head), lineWidth: space * 0.14)
        } else {
            context.fill(oval, with: .color(head))
        }
        context.fill(Path(roundedRect: bar, cornerRadius: 4), with: .color(colour.opacity(isHit ? 1 : isNow ? 0.85 : 0.6)))
        if note.shape != .whole { drawStem(note, headX: headX, headWidth: headWidth, noteY: noteY, colour: colour) }

        for dot in 0..<note.dots {
            let dotY = noteY - (note.staffPosition % 2 == 0 ? space * 0.5 : 0), dotX = headX + headWidth * (0.85 + CGFloat(dot) * 0.35)
            context.fill(Path(ellipseIn: CGRect(x: dotX, y: dotY - space * 0.12, width: space * 0.24, height: space * 0.24)), with: .color(colour))
        }
        if let sign = note.printedSign { drawSign(sign, x: x(note.start) - space * 0.5, position: note.staffPosition) }
        if note.isTiedFromPrevious, note.id > 0 {
            let from = x(score.notes[note.id - 1].start) + headWidth, curveY = noteY + space * 0.75
            context.stroke(Path {
                $0.move(to: CGPoint(x: from, y: curveY))
                $0.addQuadCurve(to: CGPoint(x: headX - headWidth * 0.3, y: curveY), control: CGPoint(x: (from + headX) / 2, y: curveY + space * 0.8))
            }, with: .color(.primary.opacity(0.8)), lineWidth: 2)
        }
    }

    /// A bubble under the note with its do-re-mi name.
    func drawName(_ note: ScoreNote) {
        let centre = CGPoint(x: x(note.start) + space * 0.65, y: y(Double(note.staffPosition)) + space * 0.55 + 22)
        guard centre.x > musicStart else { return }
        let name = context.resolve(Text(note.name).font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(.white))
        let width = max(name.measure(in: size).width + 24, 52)
        let box = CGRect(x: centre.x - width / 2, y: centre.y - 18, width: width, height: 36)
        context.fill(Path(roundedRect: box, cornerRadius: 10), with: .color(.indigo))
        context.draw(name, at: centre)
    }

    private func drawStem(_ note: ScoreNote, headX: CGFloat, headWidth: CGFloat, noteY: CGFloat, colour: Color) {
        let up = note.staffPosition < 34
        let stemX = headX + (up ? 1 : -1) * headWidth * 0.46, endY = noteY + (up ? -1 : 1) * space * 3.3
        context.stroke(line(stemX, noteY, stemX, endY), with: .color(colour), lineWidth: 1.8)
        let flags = note.shape == .sixteenth ? 2 : note.shape == .eighth ? 1 : 0
        for flag in 0..<flags {
            let direction: CGFloat = up ? 1 : -1, startY = endY + direction * CGFloat(flag) * space * 0.75
            context.stroke(Path {
                $0.move(to: CGPoint(x: stemX, y: startY))
                $0.addQuadCurve(to: CGPoint(x: stemX + space * 0.75, y: startY + direction * space * 1.5),
                                control: CGPoint(x: stemX + space * 0.9, y: startY + direction * space * 0.6))
            }, with: .color(colour), lineWidth: 2.4)
        }
    }

    private func drawRest(_ rest: ScoreRest) {
        let left = x(rest.start), centre = (left + x(rest.start + rest.beats)) / 2
        switch rest.shape {
        case .whole:
            context.fill(Path(CGRect(x: centre - space * 0.6, y: y(36), width: space * 1.2, height: space * 0.5)), with: .color(.primary))
        case .half:
            context.fill(Path(CGRect(x: left, y: y(34) - space * 0.5, width: space * 1.2, height: space * 0.5)), with: .color(.primary))
        case .quarter:
            context.stroke(Path {
                $0.move(to: CGPoint(x: left + space * 0.2, y: y(37)))
                for (dx, position) in [(0.7, 35.4), (0.25, 34.2), (0.75, 32.6)] { $0.addLine(to: CGPoint(x: left + space * dx, y: y(position))) }
                $0.addQuadCurve(to: CGPoint(x: left + space * 0.6, y: y(31)), control: CGPoint(x: left - space * 0.2, y: y(32.6)))
            }, with: .color(.primary), style: StrokeStyle(lineWidth: space * 0.17, lineJoin: .round))
        case .eighth, .sixteenth:
            let hooks = rest.shape == .eighth ? 1 : 2
            context.stroke(line(left + space * 0.75, y(35.2), left + space * 0.35, y(hooks == 1 ? 32 : 30.5)), with: .color(.primary), lineWidth: 1.8)
            for hook in 0..<hooks {
                let top = 35.0 - Double(hook) * 1.8, shift = space * 0.2 * CGFloat(hook)
                context.fill(Path(ellipseIn: CGRect(x: left - shift, y: y(top) - space * 0.2, width: space * 0.4, height: space * 0.4)), with: .color(.primary))
                context.stroke(line(left + space * 0.2 - shift, y(top - 0.3), left + space * 0.72 - shift, y(top + 0.2)), with: .color(.primary), lineWidth: 1.8)
            }
        }
    }

    /// The words, or the note names if the song has none.
    private func drawWords() {
        for note in score.notes where !note.isTiedFromPrevious && isVisible(note.start, note.end) {
            let end = score.notes[(note.id + 1)...].prefix { $0.isTiedFromPrevious }.last?.end ?? note.end
            let isNow = note.start <= beat && beat < end, isPast = end <= beat
            let colour: Color = isNow ? .accentColor : missed[note.id] != nil ? .red : .primary.opacity(isPast ? 0.4 : 0.85)
            let left = x(note.start) + space * 0.65
            // Songs without words show the note names instead.
            if !score.hasWords {
                let name = Text(note.name).font(.system(size: 24, weight: isNow ? .bold : .medium, design: .rounded))
                context.draw(name.foregroundStyle(colour), at: CGPoint(x: left, y: namesY))
            } else if let word = note.word {
                let text = Text(note.wordContinues ? word + "-" : word).font(.system(size: 25, weight: isNow ? .bold : .regular))
                context.draw(text.foregroundStyle(colour), at: CGPoint(x: left, y: namesY))
            }
        }
    }

    // MARK: Singing

    private func drawSinging(_ points: [SungPoint]) {
        // Break the line wherever the singer stopped or leapt to another note.
        var path = Path(), previous: Double?
        let first = beat - Double((nowX - musicStart) / beatWidth) - 0.5, last = beat + Double((size.width - nowX) / beatWidth) + 0.5
        for point in points where point.beat > first && point.beat < last {
            if let position = point.position {
                let place = CGPoint(x: x(point.beat), y: height(position))
                if abs((previous ?? .infinity) - position) > 2.5 { path.move(to: place) }
                // Adding a line even at the start means a very short sound still shows as a dot.
                path.addLine(to: place)
            }
            previous = point.position
        }
        // A pale edge keeps the line clear on top of the notes.
        for (colour, width) in [(Color(nsColor: .textBackgroundColor), 7.0), (.blue, 4)] {
            context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
    }

    /// Keeps very high or low singing on the screen.
    private func height(_ position: Double) -> CGFloat { min(max(y(position), 12), namesY - 24) }

    private func drawLive(_ position: Double) {
        let centre = CGPoint(x: nowX, y: height(position))
        context.fill(Path(ellipseIn: CGRect(x: centre.x - 8, y: centre.y - 8, width: 16, height: 16)), with: .color(.blue))
        context.stroke(Path(ellipseIn: CGRect(x: centre.x - 8, y: centre.y - 8, width: 16, height: 16)), with: .color(.white), lineWidth: 2.5)
    }
}
