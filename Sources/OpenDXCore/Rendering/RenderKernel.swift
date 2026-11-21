import Foundation
import os

internal struct RenderFrameRequest: Sendable {
    let context: RenderContext
    let overrideActive: Bool
    let isMusicCaptureRunning: Bool
}

internal struct RenderedFrameOutput: Sendable {
    let finalized: FinalizedFrame
    let groups: [UInt8]
}

/// Thread-safe compute kernel that executes lighting renderers, Music Sync FFT DSP,
/// frame finalization, and 5-byte range compression either synchronously (for deterministic tests)
/// or on a dedicated high-priority background queue (for live repeating timer ticks).
internal final class RenderKernel: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private let computeQueue = DispatchQueue(
        label: "\(AppBranding.bundleIdentifier).renderCompute",
        qos: .userInteractive
    )
    private var renderers: [LightingMode: any ModeRenderer]
    let audioBuffer = AudioSampleRingBuffer(capacity: MusicDSP.fftSize)
    private let musicDSP = MusicDSP()
    private let musicRenderer = MusicSyncRenderer()
    private var scratchSamples = [Float](repeating: 0, count: MusicDSP.fftSize)
    private var computerRhythmFeedPeak: Double = 0.2
    private var lastComputerRhythmFeedTime: TimeInterval?

    init(screenFrameBox: ScreenFrameBox) {
        self.renderers = [
            .staticColor: StaticColorRenderer(),
            .gradient: GradientRenderer(),
            .effects: SoftwareEffectsRenderer(),
            .screen: ScreenSyncRenderer(frameBox: screenFrameBox)
        ]
    }

    func registerRenderer(_ renderer: any ModeRenderer, for mode: LightingMode) {
        lock.withLockUnchecked {
            renderers[mode] = renderer
        }
    }

    func resetRenderer(for mode: LightingMode) {
        lock.withLockUnchecked {
            renderers[mode]?.reset()
        }
    }

    func resetAllRenderers() {
        lock.withLockUnchecked {
            for mode in renderers.keys {
                renderers[mode]?.reset()
            }
        }
    }

    func resetMusicForCaptureStart(now: TimeInterval) {
        audioBuffer.reset()
        lock.withLockUnchecked {
            musicDSP.reset()
            musicRenderer.reset()
            computerRhythmFeedPeak = 0.2
            lastComputerRhythmFeedTime = now
        }
    }

    func resetMusicStopped() {
        audioBuffer.reset()
        lock.withLockUnchecked {
            musicDSP.reset()
            musicRenderer.reset()
            computerRhythmFeedPeak = 0.2
            lastComputerRhythmFeedTime = nil
        }
    }

    func computeFrame(_ request: RenderFrameRequest) -> RenderedFrameOutput {
        let n = request.context.ledCount
        let settings = request.context.settings
        let rawColors: [LEDColor]

        if request.overrideActive {
            rawColors = RenderPipeline.orientationTestColors(ledCount: n)
        } else {
            rawColors = lock.withLockUnchecked {
                if var renderer = renderers[settings.mode] {
                    let result = renderer.render(context: request.context)
                    renderers[settings.mode] = renderer
                    return result
                }
                if settings.mode == .music {
                    guard request.isMusicCaptureRunning else {
                        return Array(repeating: .black, count: n)
                    }
                    let sampleRate = audioBuffer.snapshot(into: &scratchSamples)
                    musicDSP.process(samples: scratchSamples, sampleRate: sampleRate)
                    return musicRenderer.render(context: request.context, dsp: musicDSP)
                }
                return Array(repeating: .black, count: n)
            }
        }

        let finalized = RenderPipeline.finalize(
            colors: rawColors,
            ledCount: n,
            power: settings.power,
            brightness: settings.clampedBrightness,
            reverse: settings.reverse,
            colorOrder: settings.order
        )
        let groups = WireProtocol.toGroups(rgb: finalized.wireRGB, ledCount: n)
        return RenderedFrameOutput(finalized: finalized, groups: groups)
    }

    func computeFrameOffMainThread(_ request: RenderFrameRequest) async -> RenderedFrameOutput {
        await withCheckedContinuation { continuation in
            computeQueue.async {
                let output = self.computeFrame(request)
                continuation.resume(returning: output)
            }
        }
    }

    func computeComputerRhythmPayloadIfDue(
        now: TimeInterval,
        sensitivity: Int,
        effectIndex: Int
    ) -> [UInt8]? {
        lock.withLockUnchecked {
            let lastTime = lastComputerRhythmFeedTime ?? (now - 0.05)
            guard (now - lastTime) + 1e-9 >= 0.05 else {
                return nil
            }
            let sampleRate = audioBuffer.snapshot(into: &scratchSamples)
            musicDSP.process(samples: scratchSamples, sampleRate: sampleRate)
            let v = musicDSP.bandLevel(lowHz: 40.0, highHz: 8000.0)
            let peak = max(v, max(computerRhythmFeedPeak * 0.995, 0.1))
            computerRhythmFeedPeak = peak

            let sens = max(10, min(200, sensitivity))
            let lvl = min(1.0, max(0.0, (v / peak) * (Double(sens) / 100.0)))
            let levelByte = UInt8(min(100, max(0, Int((lvl * 100.0).rounded()))))
            let idxByte = UInt8(max(0, min(255, effectIndex)) & 0xFF)
            lastComputerRhythmFeedTime = now
            return [idxByte, levelByte]
        }
    }

    func computeComputerRhythmPayloadOffMainThread(
        now: TimeInterval,
        sensitivity: Int,
        effectIndex: Int
    ) async -> [UInt8]? {
        await withCheckedContinuation { continuation in
            computeQueue.async {
                let payload = self.computeComputerRhythmPayloadIfDue(
                    now: now,
                    sensitivity: sensitivity,
                    effectIndex: effectIndex
                )
                continuation.resume(returning: payload)
            }
        }
    }
}
