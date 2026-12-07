import AudioToolbox
import AVFoundation
import SingCore
import Synchronization

/// Listens to the microphone in small chunks and reads the note about 85 times a second. Nothing is recorded.
///
/// This talks to Core Audio directly, because AVAudioEngine's `installTap` sends a tenth of a second at a time.
final class Microphone {
    struct Failure: LocalizedError { let errorDescription: String? }

    /// Samples at a time. Smaller chunks mean less lag.
    static let chunk: UInt32 = 128

    let device: AudioDevice
    let sampleRate: Double
    /// The last moments of sound, which the singer can also hear in their headphones.
    let sound: SoundRing
    private let unit: AudioUnit
    private let queue = DispatchQueue(label: "pitch", qos: .userInteractive)
    private let timer: DispatchSourceTimer

    /// `heard` runs on a background queue, with the time the sound left the singer's mouth.
    init(device: AudioDevice, heard: @escaping @Sendable (PitchDetector.Reading, Double) -> Void) throws {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        var made: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &description),
              AudioComponentInstanceNew(component, &made) == noErr, let unit = made
        else { throw Failure(errorDescription: "The Mac's sound system didn't respond.") }

        func check(_ status: OSStatus) throws {
            guard status != noErr else { return }
            throw Failure(errorDescription: "The microphone “\(device.name)” couldn't be started (error \(status)).")
        }
        func set<T>(_ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ element: UInt32, _ value: T) -> OSStatus {
            withUnsafePointer(to: value) {
                AudioUnitSetProperty(unit, property, scope, element, $0, UInt32(MemoryLayout<T>.size))
            }
        }

        do {
            try check(set(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, UInt32(1)))
            try check(set(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, UInt32(0)))
            try check(set(kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, device.id))
            // If the microphone refuses, its usual size still works.
            _ = set(kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, Self.chunk)

            var hardware = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try check(AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size))
            guard hardware.mSampleRate > 0 else { throw Failure(errorDescription: "The microphone “\(device.name)” isn't ready.") }
            sampleRate = hardware.mSampleRate
            let mono = AudioStreamBasicDescription(
                mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
            try check(set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, mono))

            sound = SoundRing(unit: unit)
            let callback = AURenderCallbackStruct(inputProc: { context, flags, time, _, frames, _ in
                Unmanaged<SoundRing>.fromOpaque(context).takeUnretainedValue().receive(flags, time, frames)
            }, inputProcRefCon: Unmanaged.passUnretained(sound).toOpaque())
            try check(set(kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, callback))
            try check(AudioUnitInitialize(unit))
            try check(AudioOutputUnitStart(unit))
        } catch {
            AudioComponentInstanceDispose(unit)
            throw error
        }
        self.device = device
        self.unit = unit

        let detector = PitchDetector(sampleRate: sampleRate)
        let (sound, sampleRate, delay) = (sound, sampleRate, device.delay(input: true))
        let hop = Int(sampleRate / 86)
        var slice = [Float](repeating: 0, count: detector.window)
        var next = detector.window
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
        timer.setEventHandler {
            guard let latest = sound.latest else { return }
            // After a hiccup, skip to the present instead of falling further behind.
            if latest.end - next > SoundRing.capacity / 4 { next = latest.end }
            while next <= latest.end {
                sound.copy(endingAt: next, into: &slice)
                let centre = Double(next - detector.window / 2 - latest.end) / sampleRate
                heard(detector.read(slice), latest.endTime(sampleRate) + centre - delay)
                next += hop
            }
        }
        timer.activate()
    }

    /// How many samples have arrived, to notice a microphone that has gone quiet or been unplugged.
    var samplesHeard: Int { sound.latest?.end ?? 0 }
    var summary: String { "\(device.name), \(Int(sampleRate)) Hz, \(sound.latest?.frames ?? 0) samples a chunk" }

    deinit {
        timer.cancel()
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }
}

/// The last second or so of sound. The sound thread must never wait, so this uses no locks.
final class SoundRing: @unchecked Sendable {
    struct Chunk {
        var end = 0, frames = 0, startTime = 0.0
        func endTime(_ sampleRate: Double) -> Double { startTime + Double(frames) / sampleRate }
    }

    static let capacity = 1 << 17
    private static let chunkSlots = 1024, largestChunk = 8192

    private let unit: AudioUnit
    private let samples = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
    private let incoming = UnsafeMutablePointer<Float>.allocate(capacity: largestChunk)
    private let chunks = UnsafeMutablePointer<Chunk>.allocate(capacity: chunkSlots)
    private let chunkCount = Atomic<Int>(0)
    private var total = 0

    init(unit: AudioUnit) {
        self.unit = unit
        samples.initialize(repeating: 0, count: Self.capacity)
        incoming.initialize(repeating: 0, count: Self.largestChunk)
        chunks.initialize(repeating: Chunk(), count: Self.chunkSlots)
    }

    deinit {
        samples.deallocate()
        incoming.deallocate()
        chunks.deallocate()
    }

    /// Called by the sound thread.
    func receive(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ time: UnsafePointer<AudioTimeStamp>,
                 _ frames: UInt32) -> OSStatus {
        let count = Int(frames)
        guard count <= Self.largestChunk else { return noErr }
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
            mNumberChannels: 1, mDataByteSize: frames * 4, mData: UnsafeMutableRawPointer(incoming)))
        let status = AudioUnitRender(unit, flags, time, 1, frames, &list)
        guard status == noErr else { return status }
        for i in 0..<count { samples[(total + i) & (Self.capacity - 1)] = incoming[i] }
        total += count
        let index = chunkCount.load(ordering: .relaxed)
        chunks[index % Self.chunkSlots] = Chunk(
            end: total, frames: count, startTime: AVAudioTime.seconds(forHostTime: time.pointee.mHostTime))
        chunkCount.store(index + 1, ordering: .releasing)
        return noErr
    }

    var latest: Chunk? {
        let count = chunkCount.load(ordering: .acquiring)
        return count == 0 ? nil : chunks[(count - 1) % Self.chunkSlots]
    }

    subscript(place: Int) -> Float { samples[place & (Self.capacity - 1)] }

    func copy(endingAt end: Int, into slice: inout [Float]) {
        let start = end - slice.count
        for i in slice.indices { slice[i] = self[start + i] }
    }
}
