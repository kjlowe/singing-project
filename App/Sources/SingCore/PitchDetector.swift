import Accelerate
import Foundation

public enum Pitch {
    public static func midi(hz: Double) -> Double { 69 + 12 * log2(hz / 440) }
    public static func hz(midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }
}

/// Finds the note in a short slice of sound, using the McLeod pitch method.
public final class PitchDetector {
    public struct Reading: Sendable {
        /// The note as a MIDI number (60 is middle C), or nil when no clear note was heard.
        public let midi: Double?
        /// Loudness in decibels, where 0 is as loud as the microphone can record.
        public let level: Double
    }

    /// How many samples `read` needs: 40 ms, enough for low voices without adding much lag.
    public let window: Int

    private let sampleRate: Double
    private let shortestLag: Int
    private let longestLag: Int
    private let quietest: Double
    /// How quiet the room is, and how loud the singer gets. Both are learned while listening.
    private var background = -67.0, loudest = -45.0
    private let clearest: Double
    private var x: [Float]
    private var match: [Double]

    public init(sampleRate: Double, quietest: Double = -55, clearest: Double = 0.85) {
        self.sampleRate = sampleRate
        self.quietest = quietest
        self.clearest = clearest
        window = Int(sampleRate * 0.040)
        shortestLag = Int(sampleRate / 1200)
        longestLag = min(window / 2, Int(sampleRate / 70))
        x = Array(repeating: 0, count: window)
        match = Array(repeating: 0, count: longestLag + 2)
    }

    public func read(_ samples: UnsafePointer<Float>) -> Reading {
        // Take out rumble and any constant offset, which microphones often add. Starting from the average
        // matters: starting from the first sample adds a click that hides low notes.
        let keep = Float(1 / (1 + 2 * Double.pi * 60 / sampleRate))
        var previousIn: Float = 0, previousOut: Float = 0
        vDSP_meanv(samples, 1, &previousIn, vDSP_Length(window))
        for i in 0..<window {
            previousOut = keep * (previousOut + samples[i] - previousIn)
            previousIn = samples[i]
            x[i] = previousOut
        }

        var energy: Float = 0
        vDSP_svesq(x, 1, &energy, vDSP_Length(window))
        let level = 10 * log10(Double(energy) / Double(window) + 1e-12)
        // With a quiet microphone, listen for quieter singing. It still has to stand out from the room,
        // and not be so much quieter than the singer that it's really the piano leaking from the headphones.
        background = max(min(level, background + 0.006), -95)
        let cutOff = min(max(background + 12, loudest - 32, -77), quietest)
        guard level > cutOff else { return Reading(midi: nil, level: level) }

        // How well does the sound match itself when shifted by each lag? 1 is a perfect match.
        var remaining = 2 * Double(energy)
        x.withUnsafeBufferPointer { x in
            let base = x.baseAddress!
            for lag in 0..<match.count {
                if lag > 0 {
                    let first = Double(base[lag - 1]), last = Double(base[window - lag])
                    remaining -= first * first + last * last
                }
                var product: Float = 0
                vDSP_dotpr(base, 1, base + lag, 1, &product, vDSP_Length(window - lag))
                match[lag] = remaining > 1e-9 ? 2 * Double(product) / remaining : 0
            }
        }

        // Keep the best lag from each hump, then take the first one that is nearly as good as the best.
        var humps: [Int] = []
        var lag = 1
        while lag <= longestLag, match[lag] > 0 { lag += 1 }
        while lag <= longestLag {
            while lag <= longestLag, match[lag] <= 0 { lag += 1 }
            var best = lag
            while lag <= longestLag, match[lag] > 0 {
                if match[lag] > match[best] { best = lag }
                lag += 1
            }
            if best >= shortestLag, best <= longestLag, match[best] >= match[best + 1] { humps.append(best) }
        }
        guard let top = humps.map({ match[$0] }).max(), top >= clearest,
              let peak = humps.first(where: { match[$0] >= 0.9 * top })
        else { return Reading(midi: nil, level: level) }

        loudest = max(level, loudest - 0.002)
        let (a, b, c) = (match[peak - 1], match[peak], match[peak + 1])
        let curve = a - 2 * b + c
        let exact = Double(peak) + (curve == 0 ? 0 : (a - c) / (2 * curve))
        return Reading(midi: Pitch.midi(hz: sampleRate / exact), level: level)
    }
}
