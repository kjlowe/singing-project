import AVFoundation
import SingCore

/// The music for one song at one speed, made before it plays so that the timing is exact.
struct Backing: @unchecked Sendable {
    /// The count-in clicks and the first note. Always heard.
    let countInSound: AVAudioPCMBuffer
    /// The music, which can be switched off.
    let piano: AVAudioPCMBuffer
    let beatsPerSecond: Double
    let countIn: Double

    static let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!

    init(score: Score, speed: Double, from: Double = 0) throws {
        beatsPerSecond = score.tempo * speed / 60
        // One bar, or more if the bars are very short.
        var countIn = max(score.beatsPerBar, 1)
        while countIn < 3 { countIn *= 2 }
        self.countIn = countIn
        let (beatsPerSecond, sung) = (beatsPerSecond, Self.joinTies(score.notes).filter { $0.start >= from - 0.001 })
        func seconds(_ beat: Double) -> Double { (beat - from + countIn) / beatsPerSecond }

        let played = score.piano.isEmpty ? sung.map { PianoNote(start: $0.start, beats: $0.beats, midi: $0.midi) } : score.piano.filter { $0.start >= from - 0.001 }
        // Play the tune louder than its harmonies, so it's easy to follow.
        func isTune(_ note: PianoNote) -> Bool { sung.contains { $0.midi == note.midi && abs($0.start - note.start) < 0.05 } }
        piano = try Self.playPiano(played.map { note in
            // Let go a little early, so that a repeated note sounds like two notes.
            let length = max(note.beats / beatsPerSecond - 0.03, 0.05)
            return (note.midi, seconds(note.start), score.pianoOnlyStartsNotes ? min(length, 1) : length, isTune(note) ? 95 : 65)
        }, seconds: seconds(score.length) + 1.5)

        let first = sung.first.map { [($0.midi, 0.0, min(2 / beatsPerSecond, 1.5), UInt8(95))] } ?? []
        countInSound = try Self.playPiano(first, seconds: seconds(from) + 0.5)
        for beat in 0..<Int(countIn.rounded(.up)) {
            Self.addClick(to: countInSound, at: Double(beat) / beatsPerSecond, hz: beat == 0 ? 2400 : 1800)
        }
    }

    private static func joinTies(_ notes: [ScoreNote]) -> [ScoreNote] {
        notes.reduce(into: []) { joined, note in
            if note.isTiedFromPrevious, let last = joined.indices.last {
                joined[last].beats = note.end - joined[last].start
            } else {
                joined.append(note)
            }
        }
    }

    /// Plays notes on the piano that comes with macOS, into memory rather than out loud.
    private static func playPiano(_ notes: [(midi: Int, start: Double, length: Double, velocity: UInt8)], seconds: Double) throws -> AVAudioPCMBuffer {
        let engine = AVAudioEngine(), sampler = AVAudioUnitSampler()
        let stereo = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2)!
        try engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 4096)
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: stereo)
        try engine.start()
        defer { engine.stop() }
        try sampler.loadSoundBankInstrument(
            at: URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"),
            program: 0, bankMSB: 0x79, bankLSB: 0)

        let total = Int(seconds * format.sampleRate)
        let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total))!
        let block = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 4096)!
        result.frameLength = AVAudioFrameCount(total)
        let output = result.floatChannelData![0]
        output.update(repeating: 0, count: total)

        var events = notes.flatMap { note in
            [(frame: Int(note.start * format.sampleRate), midi: UInt8(clamping: note.midi), velocity: note.velocity, on: true),
             (frame: Int((note.start + note.length) * format.sampleRate), midi: UInt8(clamping: note.midi), velocity: UInt8(0), on: false)]
        }
        events.sort { ($0.frame, $0.on ? 1 : 0) < ($1.frame, $1.on ? 1 : 0) }

        var frame = 0, next = 0
        while frame < total {
            while next < events.count, events[next].frame <= frame {
                let event = events[next]
                if event.on { sampler.startNote(event.midi, withVelocity: event.velocity, onChannel: 0) } else { sampler.stopNote(event.midi, onChannel: 0) }
                next += 1
            }
            let until = next < events.count ? min(events[next].frame, total) : total
            let count = min(until - frame, 4096)
            guard try engine.renderOffline(AVAudioFrameCount(count), to: block) == .success, block.frameLength > 0
            else { throw Microphone.Failure(errorDescription: "The piano sound couldn't be made.") }
            let (left, right) = (block.floatChannelData![0], block.floatChannelData![1])
            for i in 0..<Int(block.frameLength) { output[frame + i] = (left[i] + right[i]) / 2 }
            frame += Int(block.frameLength)
        }

        // The system piano is quiet. Bring it up to a comfortable level.
        let peak = (0..<total).reduce(Float(0)) { max($0, abs(output[$1])) }
        if peak > 0 { for i in 0..<total { output[i] *= 0.6 / peak } }
        return result
    }

    private static func addClick(to buffer: AVAudioPCMBuffer, at time: Double, hz: Double) {
        let start = Int(time * format.sampleRate), samples = buffer.floatChannelData![0]
        for i in 0..<Int(0.03 * format.sampleRate) where start + i < Int(buffer.frameLength) {
            let t = Double(i) / format.sampleRate
            samples[start + i] += Float(0.3 * sin(2 * .pi * hz * t) * exp(-t * 150))
        }
    }
}

/// Plays a `Backing` out loud.
final class BackingPlayer {
    private let engine = AVAudioEngine()
    private let countInNode = AVAudioPlayerNode(), pianoNode = AVAudioPlayerNode()

    init() {
        for node in [countInNode, pianoNode] {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: Backing.format)
        }
    }

    var pianoIsOn = true { didSet { pianoNode.volume = pianoIsOn ? 1 : 0 } }

    /// Starts both parts together and returns the moment they start.
    func play(_ backing: Backing) throws -> Double {
        stop()
        try engine.start()
        countInNode.scheduleBuffer(backing.countInSound)
        pianoNode.scheduleBuffer(backing.piano)
        let start = CACurrentMediaTime() + 0.3
        let when = AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: start))
        countInNode.play(at: when)
        pianoNode.play(at: when)
        return start
    }

    func stop() {
        countInNode.stop()
        pianoNode.stop()
        engine.stop()
    }
}
