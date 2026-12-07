import AVFoundation
import SingCore
import Synchronization

/// Plays the singer's voice into their headphones as they sing. Nothing is recorded.
final class Headphones {
    private let engine = AVAudioEngine()
    private let loudness: Loudness

    private final class Loudness: Sendable {
        let value: Atomic<UInt32>
        init(_ decibels: Double) { value = Atomic(Self.bits(decibels)) }
        static func bits(_ decibels: Double) -> UInt32 { Float(pow(10, decibels / 20)).bitPattern }
    }

    /// `volume` is how many decibels to turn the microphone up by.
    init(microphone: Microphone, output: AudioDevice, volume: Double) throws {
        let (sound, loudness) = (microphone.sound, Loudness(volume))
        self.loudness = loudness
        // One device, such as an audio interface, keeps the microphone and headphones in step. Two need some slack.
        var voice = HeadphoneVoice(sampleRate: microphone.sampleRate, spare: microphone.device == output ? 0 : 256)
        let format = AVAudioFormat(standardFormatWithSampleRate: microphone.sampleRate, channels: 1)!
        let node = AVAudioSourceNode(format: format) { isSilent, _, frames, list in
            let buffer = UnsafeMutableAudioBufferListPointer(list)[0]
            guard let out = buffer.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let count = Int(frames)
            guard let latest = sound.latest, let start = voice.place(count: count, end: latest.end, chunk: latest.frames) else {
                out.update(repeating: 0, count: count)
                isSilent.pointee = true
                return noErr
            }
            let volume = Float(bitPattern: loudness.value.load(ordering: .relaxed))
            for i in 0..<count { out[i] = voice.play(sound[start + i], volume: volume) }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        try engine.start()
        // Small chunks, so the voice doesn't lag behind the singer.
        var frames = Microphone.chunk
        if let unit = engine.outputNode.audioUnit {
            AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, 4)
        }
    }

    var volume = 0.0 { didSet { loudness.value.store(Loudness.bits(volume), ordering: .relaxed) } }
    /// False after macOS stops the sound, for example when the headphones' settings change.
    var isRunning: Bool { engine.isRunning }

    deinit { engine.stop() }
}
