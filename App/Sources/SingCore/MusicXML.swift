import Foundation

/// Reads a song from a MusicXML file, such as one exported from MuseScore: the tune to sing and the piano part.
public enum MusicXML {
    public struct Failure: LocalizedError {
        public let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    public struct Result: Sendable {
        public let score: Score
        /// Things in the file that the app leaves out.
        public let warnings: [String]
    }

    public static func load(_ url: URL) throws -> Result {
        let name = url.deletingPathExtension().lastPathComponent
        let data = try Data(contentsOf: url)
        // Compressed .mxl files are zip files, which always start with "PK".
        return try parse(data.starts(with: Data("PK".utf8)) ? unzip(url) : data, fallbackTitle: name)
    }

    public static func parse(_ data: Data, fallbackTitle: String = "My song") throws -> Result {
        guard let document = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
              let root = document.rootElement(), root.name == "score-partwise"
        else { throw Failure("This isn't a MusicXML file the app can read. In MuseScore, choose File, Export, MusicXML.") }

        // The singer's part is the one with words.
        let parts = root.elements(forName: "part")
        guard let part = parts.first(where: { !$0.all("measure/note/lyric").isEmpty }) ?? parts.first
        else { throw Failure("This file has no music in it.") }
        let voice = (part.all("measure/note[lyric]").first ?? part.all("measure/note[pitch]").first)?.text("voice")

        var notes: [ScoreNote] = [], rests: [ScoreRest] = [], barlines: [Double] = []
        var divisions = 1.0, fifths = 0, beatsPerBar = 4.0, barStart = 0.0, tieIsOpen = false

        let measures = part.elements(forName: "measure")
        let order = playingOrder(measures)
        var barStarts: [Double] = []
        for (index, pass) in order {
            let measure = measures[index]
            barStarts.append(barStart)
            var now = barStart, barEnd = barStart
            for item in measure.children?.compactMap({ $0 as? XMLElement }) ?? [] {
                let beats = (item.number("duration") ?? 0) / divisions
                switch item.name {
                case "attributes":
                    divisions = item.number("divisions") ?? divisions
                    if barStart == 0 { fifths = Int(item.number("key/fifths") ?? Double(fifths)) }
                    if barStart == 0, let top = item.number("time/beats"), let bottom = item.number("time/beat-type") {
                        beatsPerBar = top * 4 / bottom
                    }
                case "backup": now -= beats
                case "forward": now += beats
                case "note" where item.elements(forName: "grace").isEmpty:
                    let isChord = !item.elements(forName: "chord").isEmpty
                    if item.text("voice") == voice { add(item, at: now, beats: beats, isChord: isChord, verse: pass) }
                    if !isChord { now += beats }
                default: break
                }
                barEnd = max(barEnd, now)
            }
            barStart = barEnd
            barlines.append(barEnd)
        }

        func add(_ item: XMLElement, at start: Double, beats: Double, isChord: Bool, verse: Int) {
            let shape: NoteShape = switch item.text("type") {
            case "whole", "breve": .whole
            case "half": .half
            case "quarter": .quarter
            case "eighth": .eighth
            case nil: beats >= 4 ? .whole : beats >= 2 ? .half : beats >= 1 ? .quarter : .eighth
            default: .sixteenth
            }
            guard let letter = item.text("pitch/step"), let step = ["C", "D", "E", "F", "G", "A", "B"].firstIndex(of: letter),
                  let octave = item.number("pitch/octave")
            else {
                if !isChord, !item.elements(forName: "rest").isEmpty { rests.append(ScoreRest(start: start, beats: beats, shape: shape)) }
                return
            }
            var note = ScoreNote(start: start, beats: beats, step: step, octave: Int(octave), alter: Int(item.number("pitch/alter") ?? 0))
            note.shape = shape
            note.dots = item.elements(forName: "dot").count
            if isChord {
                // Follow the top note, which is nearly always the tune.
                if let last = notes.last, note.midi > last.midi {
                    (note.start, note.word, note.wordContinues) = (last.start, last.word, last.wordContinues)
                    notes[notes.count - 1] = note
                }
                return
            }
            let ties = item.elements(forName: "tie").compactMap { $0.attribute(forName: "type")?.stringValue }
            note.isTiedFromPrevious = tieIsOpen && ties.contains("stop") && notes.last?.midi == note.midi
            tieIsOpen = ties.contains("start")
            let verses = item.elements(forName: "lyric")
            if let lyric = verses.first(where: { $0.attribute(forName: "number")?.stringValue == "\(verse)" }) ?? verses.first {
                note.word = lyric.elements(forName: "text").compactMap(\.stringValue).joined(separator: " ")
                note.wordContinues = ["begin", "middle"].contains(lyric.text("syllabic"))
            }
            notes.append(note)
        }

        guard !notes.isEmpty else { throw Failure("This file has no notes to sing.") }

        var warnings: [String] = []
        if !part.all("measure//sound[@dacapo or @dalsegno or @tocoda]").isEmpty {
            warnings.append("This file has jumps in it, such as D.S. or Coda. The app plays straight past them.")
        }
        if Set(root.all("part/measure//sound[@tempo]").compactMap { $0.attribute(forName: "tempo")?.stringValue }).count > 1 {
            warnings.append("This song changes speed. The app plays it all at its starting speed.")
        }
        let tempo = root.all("part/measure//sound[@tempo]").first?.attribute(forName: "tempo")?.stringValue.flatMap(Double.init)
        let title = root.text("work/work-title") ?? root.text("movement-title") ?? fallbackTitle
        // With no speed in the file, use 120 beats a minute, as MuseScore does.
        var score = Score(title: title, notes: notes, rests: rests, barlines: barlines, length: barStart,
                          beatsPerBar: beatsPerBar, tempo: min(max(tempo ?? 120, 30), 240), fifths: min(max(fifths, -7), 7))
        // The piano plays everything on the page: the tune and its harmonies.
        score.piano = MIDISong.oneKeyEach(parts.flatMap { pianoNotes($0, order: order.map(\.index), barStarts: barStarts) })
        return Result(score: score, warnings: warnings)
    }

    /// The order to play the bars in, following repeat signs and first and second endings.
    private static func playingOrder(_ measures: [XMLElement]) -> [(index: Int, pass: Int)] {
        // Which times through each bar is played. Nil means every time.
        var endings: [Set<Int>?] = [], open: Set<Int>?
        for measure in measures {
            let marks = measure.all("barline/ending")
            if let start = marks.first(where: { $0.attribute(forName: "type")?.stringValue == "start" }) {
                let numbers = start.attribute(forName: "number")?.stringValue ?? ""
                open = Set(numbers.split { !$0.isNumber }.compactMap { Int($0) })
            }
            endings.append(open?.isEmpty == true ? nil : open)
            if marks.contains(where: { $0.attribute(forName: "type")?.stringValue != "start" }) { open = nil }
        }

        var order: [(index: Int, pass: Int)] = [], index = 0, sectionStart = 0, pass = 1
        while index < measures.count {
            let repeats = measures[index].all("barline/repeat")
            if repeats.contains(where: { $0.attribute(forName: "direction")?.stringValue == "forward" }), sectionStart != index {
                (sectionStart, pass) = (index, 1)
            }
            // The bar after the last ending starts a new section.
            if pass > 1, index > 0, endings[index - 1] != nil, endings[index] == nil, sectionStart != index { (sectionStart, pass) = (index, 1) }
            let isPlayed = endings[index]?.contains(pass) ?? true
            if isPlayed { order.append((index, pass)) }
            if isPlayed, let back = repeats.first(where: { $0.attribute(forName: "direction")?.stringValue == "backward" }) {
                let times = min(back.attribute(forName: "times")?.stringValue.flatMap { Int($0) } ?? 2, 8)
                // A bar marked for one ending goes back as long as there's a later ending still to play.
                let last = max(times, endings[index]?.max().map { min($0, 8) + 1 } ?? 0)
                if pass < last {
                    pass += 1
                    index = sectionStart
                    continue
                }
                (sectionStart, pass) = (index + 1, 1)
            }
            index += 1
        }
        return order
    }

    /// Every note in a part, with tied notes joined.
    private static func pianoNotes(_ part: XMLElement, order: [Int], barStarts: [Double]) -> [PianoNote] {
        let measures = part.elements(forName: "measure")
        var notes: [PianoNote] = [], divisions = 1.0
        var held: [Int: Int] = [:] // where in `notes` each tied note started
        for (index, barStart) in zip(order, barStarts) where index < measures.count {
            var now = barStart, chordStart = barStart
            for item in measures[index].children?.compactMap({ $0 as? XMLElement }) ?? [] {
                let beats = (item.number("duration") ?? 0) / divisions
                switch item.name {
                case "attributes": divisions = item.number("divisions") ?? divisions
                case "backup": now -= beats
                case "forward": now += beats
                case "note" where item.elements(forName: "grace").isEmpty:
                    if item.elements(forName: "chord").isEmpty {
                        chordStart = now
                        now += beats
                    }
                    guard let step = item.text("pitch/step").flatMap({ ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][$0] }),
                          let octave = item.number("pitch/octave") else { continue }
                    let midi = 12 * (Int(octave) + 1) + step + Int(item.number("pitch/alter") ?? 0)
                    let ties = item.elements(forName: "tie").compactMap { $0.attribute(forName: "type")?.stringValue }
                    if ties.contains("stop"), let first = held[midi], abs(notes[first].start + notes[first].beats - chordStart) < 0.01 {
                        notes[first].beats += beats
                    } else {
                        notes.append(PianoNote(start: chordStart, beats: beats, midi: midi))
                        held[midi] = notes.count - 1
                    }
                    if !ties.contains("start") { held[midi] = nil }
                default: break
                }
            }
        }
        return notes
    }

    private static func unzip(_ url: URL) throws -> Data {
        let contents = try run("/usr/bin/unzip", "-p", url.path, "META-INF/container.xml")
        let container = try? XMLDocument(data: contents, options: [.nodeLoadExternalEntitiesNever])
        guard let path = container?.rootElement()?.all("rootfiles/rootfile").first?.attribute(forName: "full-path")?.stringValue,
              !path.hasPrefix("-")
        else { throw Failure("This .mxl file looks damaged. Try exporting it again.") }
        return try run("/usr/bin/unzip", "-p", url.path, path)
    }

    private static func run(_ tool: String, _ arguments: String...) throws -> Data {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }
}

private extension XMLElement {
    func all(_ path: String) -> [XMLElement] { ((try? nodes(forXPath: path)) ?? []).compactMap { $0 as? XMLElement } }
    func text(_ path: String) -> String? {
        let text = all(path).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
    func number(_ path: String) -> Double? { text(path).flatMap(Double.init) }
}
