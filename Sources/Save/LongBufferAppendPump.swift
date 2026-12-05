import DequeModule
import Foundation
import Synchronization

public struct LongBufferAppendStats: Sendable {
    public let pendingSamples: Int
    public let droppedSamples: Int
}

public final class LongBufferAppendPump: Sendable {
    private enum PendingSample: Sendable {
        case video(LongBufferSample)
        case systemAudio(LongBufferSample)
        case microphone(LongBufferSample)
    }

    private struct State {
        var pendingSamples: Deque<PendingSample> = []
        var isDraining = false
        var drainGeneration = 0
        var droppedSamples = 0
    }

    private let recorders: [LongBufferRecorder]
    private let maxPendingSamples: Int
    private let state = Mutex(State())

    public init(recorder: LongBufferRecorder, maxPendingSamples: Int = 240) {
        self.recorders = [recorder]
        self.maxPendingSamples = max(1, maxPendingSamples)
    }

    public init(recorders: [LongBufferRecorder], maxPendingSamples: Int = 240) {
        self.recorders = recorders
        self.maxPendingSamples = max(1, maxPendingSamples)
    }

    public func enqueueVideo(_ sample: LongBufferSample) {
        enqueue(.video(sample))
    }

    public func enqueueSystemAudio(_ sample: LongBufferSample) {
        enqueue(.systemAudio(sample))
    }

    public func enqueueMicrophone(_ sample: LongBufferSample) {
        enqueue(.microphone(sample))
    }

    public func reset() {
        state.withLock { state in
            state.pendingSamples.removeAll(keepingCapacity: true)
            state.isDraining = false
            state.drainGeneration += 1
            state.droppedSamples = 0
        }
    }

    public func snapshot() -> LongBufferAppendStats {
        state.withLock { state in
            LongBufferAppendStats(
                pendingSamples: state.pendingSamples.count,
                droppedSamples: state.droppedSamples
            )
        }
    }

    /// Samples are only queued while a recorder is switched on. Extended
    /// replay and session recording are both off by default, and every
    /// encoded frame and audio buffer used to be queued, handed to a task and
    /// passed to each recorder just to be dropped there.
    private func enqueue(_ sample: PendingSample) {
        guard recorders.contains(where: \.acceptsSamples) else { return }

        let generationToStart: Int? = state.withLock { state in
            if state.pendingSamples.count >= maxPendingSamples {
                _ = state.pendingSamples.popFirst()
                state.droppedSamples += 1
            }
            state.pendingSamples.append(sample)
            guard !state.isDraining else { return nil }
            state.isDraining = true
            return state.drainGeneration
        }

        if let generation = generationToStart {
            startDrainLoop(generation: generation)
        }
    }

    private func startDrainLoop(generation: Int) {
        let recorders = self.recorders
        Task.detached(priority: .userInitiated) { [weak self] in
            while let self {
                let nextSample: PendingSample? = self.state.withLock { state in
                    guard state.drainGeneration == generation else { return nil }
                    guard let sample = state.pendingSamples.popFirst() else {
                        state.isDraining = false
                        return nil
                    }
                    return sample
                }
                guard let nextSample else { return }

                switch nextSample {
                case .video(let sample):
                    for recorder in recorders where recorder.acceptsSamples {
                        await recorder.appendVideo(sample)
                    }
                case .systemAudio(let sample):
                    for recorder in recorders where recorder.acceptsSamples {
                        await recorder.appendSystemAudio(sample)
                    }
                case .microphone(let sample):
                    for recorder in recorders where recorder.acceptsSamples {
                        await recorder.appendMicrophone(sample)
                    }
                }
            }
        }
    }
}
