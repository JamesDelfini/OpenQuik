import Accelerate
import Foundation
import os

/// Lock-protected circular mono PCM buffer safe to feed from realtime audio callbacks.
final class AudioSampleRingBuffer: Sendable {
    private struct State {
        var buffer: [Float]
        var writeIndex: Int = 0
        var sampleRate: Double = 48_000.0
    }

    private let capacity: Int
    private let state: OSAllocatedUnfairLock<State>

    init(capacity: Int = MusicDSP.fftSize) {
        self.capacity = max(1, capacity)
        self.state = OSAllocatedUnfairLock(
            initialState: State(buffer: [Float](repeating: 0, count: max(1, capacity)))
        )
    }

    func append(_ chunk: AudioPCMChunk) {
        let samples = chunk.samples
        guard !samples.isEmpty else { return }
        let sr = chunk.sampleRate

        state.withLock { s in
            if sr > 0 {
                s.sampleRate = sr
            }
            let cap = capacity
            if samples.count >= cap {
                let start = samples.count - cap
                for i in 0..<cap {
                    s.buffer[i] = samples[start + i]
                }
                s.writeIndex = 0
            } else {
                var idx = s.writeIndex
                for sample in samples {
                    s.buffer[idx] = sample
                    idx += 1
                    if idx == cap { idx = 0 }
                }
                s.writeIndex = idx
            }
        }
    }

    func reset() {
        state.withLock { s in
            for i in 0..<s.buffer.count {
                s.buffer[i] = 0
            }
            s.writeIndex = 0
        }
    }

    /// Copies the latest `capacity` chronological samples into `destination` and returns the sample rate.
    func snapshot(into destination: inout [Float]) -> Double {
        let (ring, writeIndex, sampleRate) = state.withLock { s in
            (s.buffer, s.writeIndex, s.sampleRate)
        }
        if destination.count != capacity {
            destination = [Float](repeating: 0, count: capacity)
        }
        let cap = capacity
        let tailCount = cap - writeIndex
        for i in 0..<tailCount {
            destination[i] = ring[writeIndex + i]
        }
        for i in 0..<writeIndex {
            destination[tailCount + i] = ring[i]
        }
        return sampleRate
    }
}

/// OpenDX-parity 2048-point real FFT spectrum analyzer backed by Apple Accelerate (`vDSP`).
///
/// Matches Web Audio `AnalyserNode` defaults used by OpenDX:
/// - `fftSize = 2048`, `frequencyBinCount = 1024`
/// - Hann window, `1 / (2 * 2048)` vDSP normalization
/// - `smoothingTimeConstant = 0.55`
/// - `minDecibels = -100`, `maxDecibels = -30` mapped to `0...255`
/// - Band level averaging: `0.5 * mean + 0.5 * max`
final class MusicDSP {
    static let fftSize = 2048
    static let halfSize = 1024
    static let frequencyBinCount = 1024
    static let log2n: vDSP_Length = 11

    static let smoothingTimeConstant: Float = 0.55
    static let minDecibels: Float = -100.0
    static let maxDecibels: Float = -30.0

    private let fftSetup: vDSP.FFT<DSPSplitComplex>
    private let hannWindow: [Float]

    private var windowedSamples: [Float]
    private var inputReal: [Float]
    private var inputImag: [Float]
    private var outputReal: [Float]
    private var outputImag: [Float]
    private var smoothedMagnitudes: [Float]

    private(set) var byteFrequencyData: [UInt8]
    private(set) var sampleRate: Double = 48_000.0

    init() {
        guard let setup = vDSP.FFT(log2n: Self.log2n, radix: .radix2, ofType: DSPSplitComplex.self) else {
            preconditionFailure("Failed to initialize 2048-point vDSP real FFT")
        }
        self.fftSetup = setup
        self.hannWindow = vDSP.window(
            ofType: Float.self,
            usingSequence: .hanningDenormalized,
            count: Self.fftSize,
            isHalfWindow: false
        )
        self.windowedSamples = [Float](repeating: 0, count: Self.fftSize)
        self.inputReal = [Float](repeating: 0, count: Self.halfSize)
        self.inputImag = [Float](repeating: 0, count: Self.halfSize)
        self.outputReal = [Float](repeating: 0, count: Self.halfSize)
        self.outputImag = [Float](repeating: 0, count: Self.halfSize)
        self.smoothedMagnitudes = [Float](repeating: 0, count: Self.frequencyBinCount)
        self.byteFrequencyData = [UInt8](repeating: 0, count: Self.frequencyBinCount)
    }

    func reset() {
        for i in 0..<Self.frequencyBinCount {
            smoothedMagnitudes[i] = 0
            byteFrequencyData[i] = 0
        }
    }

    func process(samples: [Float], sampleRate: Double) {
        if sampleRate > 0 {
            self.sampleRate = sampleRate
        }
        guard samples.count == Self.fftSize else { return }

        vDSP.multiply(samples, hannWindow, result: &windowedSamples)

        for k in 0..<Self.halfSize {
            inputReal[k] = windowedSamples[2 * k]
            inputImag[k] = windowedSamples[2 * k + 1]
        }

        inputReal.withUnsafeMutableBufferPointer { inR in
            inputImag.withUnsafeMutableBufferPointer { inI in
                outputReal.withUnsafeMutableBufferPointer { outR in
                    outputImag.withUnsafeMutableBufferPointer { outI in
                        let splitIn = DSPSplitComplex(
                            realp: inR.baseAddress!,
                            imagp: inI.baseAddress!
                        )
                        var splitOut = DSPSplitComplex(
                            realp: outR.baseAddress!,
                            imagp: outI.baseAddress!
                        )
                        fftSetup.forward(input: splitIn, output: &splitOut)
                    }
                }
            }
        }

        let invScale: Float = 1.0 / Float(2 * Self.fftSize)
        let smooth = Self.smoothingTimeConstant
        let oneMinusSmooth: Float = 1.0 - smooth
        let minDB = Self.minDecibels
        let dbRange = Self.maxDecibels - Self.minDecibels

        // Bin 0 (DC): Nyquist is packed in outputImag[0] and excluded from 0..<1024
        let mag0 = abs(outputReal[0]) * invScale
        let sm0 = smooth * smoothedMagnitudes[0] + oneMinusSmooth * mag0
        smoothedMagnitudes[0] = sm0
        byteFrequencyData[0] = Self.magnitudeToByte(sm0, minDB: minDB, dbRange: dbRange)

        // Bins 1..<1024
        for k in 1..<Self.frequencyBinCount {
            let mag = hypot(outputReal[k], outputImag[k]) * invScale
            let sm = smooth * smoothedMagnitudes[k] + oneMinusSmooth * mag
            smoothedMagnitudes[k] = sm
            byteFrequencyData[k] = Self.magnitudeToByte(sm, minDB: minDB, dbRange: dbRange)
        }
    }

    private static func magnitudeToByte(_ magnitude: Float, minDB: Float, dbRange: Float) -> UInt8 {
        let db: Float = magnitude > 0 ? 20.0 * log10(magnitude) : minDB
        let normalized = max(0.0, min(1.0, (db - minDB) / dbRange))
        return UInt8((normalized * 255.0).rounded())
    }

    /// Computes OpenDX's blended band energy `(0.5 * mean + 0.5 * max) / 255.0` across `[lowHz, highHz)`.
    func bandLevel(lowHz: Double, highHz: Double) -> Double {
        let hz = sampleRate / Double(Self.fftSize)
        guard hz > 0 else { return 0 }
        let a = max(1, Int(floor(lowHz / hz)))
        let b = max(a + 1, Int(ceil(highHz / hz)))
        let upper = min(b, Self.frequencyBinCount)
        guard a < upper else { return 0 }

        var sum = 0.0
        var maxVal = 0.0
        for i in a..<upper {
            let v = Double(byteFrequencyData[i])
            sum += v
            if v > maxVal {
                maxVal = v
            }
        }
        return (0.5 * sum / Double(b - a) + 0.5 * maxVal) / 255.0
    }
}
