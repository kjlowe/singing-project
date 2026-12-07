import Foundation

/// Gets the singer's voice ready for their headphones: picks the newest sound, turns it up and keeps it from ever being too loud.
/// Runs on the sound thread, so it never waits or sets aside memory.
public struct HeadphoneVoice {
    /// The loudest the voice can get, where 1 is full volume. The piano peaks at 0.6.
    public static let ceiling: Float = 0.5

    private let lowCut: Float, rise: Float, release: Float
    /// Extra samples kept in hand when the microphone and headphones don't run in step.
    private var spare: Int
    private var next: Int?
    private var lastEnd = 0
    private var gain: Float = 0, peak: Float = 0, previousIn: Float = 0, previousOut: Float = 0

    public init(sampleRate: Double, spare: Int) {
        self.spare = spare
        lowCut = Float(1 / (1 + 2 * Double.pi * 60 / sampleRate))
        rise = Float(1 - exp(-1 / (0.01 * sampleRate)))
        release = Float(exp(-1 / (0.15 * sampleRate)))
    }

    /// Where to read the next `count` samples from, or nil to stay silent.
    /// `end` is how much the microphone has sent in all, and `chunk` how much it sends at a time.
    public mutating func place(count: Int, end: Int, chunk: Int) -> Int? {
        defer { lastEnd = end }
        if let start = next, start + count > end {
            // Ran out. Keep a little more in hand from now on.
            next = nil
            spare = min(spare + 64, 4096)
            return nil
        }
        // Start, or catch up after falling behind. Fade in so that it doesn't click.
        if next == nil || end - next! > count + spare + 2 * chunk + 256 {
            guard end > lastEnd, lastEnd > 0, end >= count + spare else { return nil }
            next = end - count - spare
            gain = 0
        }
        defer { next! += count }
        return next
    }

    /// Turns one sample up by `volume`, without rumble and never above the ceiling.
    public mutating func play(_ sample: Float, volume: Float) -> Float {
        gain += (volume - gain) * rise
        previousOut = lowCut * (previousOut + sample - previousIn)
        previousIn = sample
        let loud = previousOut * gain
        peak = max(abs(loud), peak * release)
        return peak > Self.ceiling ? loud * Self.ceiling / peak : loud
    }
}
