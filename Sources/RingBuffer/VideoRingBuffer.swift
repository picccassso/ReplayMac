import Foundation
@preconcurrency import CoreMedia
import DequeModule

public final class VideoRingBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var deque = Deque<CMSampleBuffer>()
    private var keyframeIndices: [Int] = []
    private var _currentMemoryBytes: Int = 0

    // Caps are only touched under `lock`: the main actor updates them from
    // settings while capture threads read them during append/eviction.
    private var _timeCap: TimeInterval
    private var _memoryCap: Int

    /// Buffered duration to keep. Once the buffer is that full it never drops
    /// back below it: whole GOPs are only evicted while the rest still spans
    /// `timeCap`, so the buffer can briefly run over by up to one GOP. Setting
    /// it does not evict on its own; the next append (or an explicit
    /// `trimToDuration`) applies the new cap.
    public var timeCap: TimeInterval {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _timeCap
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _timeCap = newValue
        }
    }

    public var memoryCap: Int {
        lock.lock()
        defer { lock.unlock() }
        return _memoryCap
    }

    public init(timeCap: TimeInterval = 30.0, memoryCap: Int = 1_500_000_000) {
        self._timeCap = timeCap
        self._memoryCap = memoryCap
    }

    public func setMemoryCap(_ bytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        _memoryCap = max(bytes, 0)
        evictIfNeeded()
    }

    public func append(encodedSample: CMSampleBuffer) {
        lock.lock()
        defer { lock.unlock() }

        deque.append(encodedSample)
        _currentMemoryBytes += CMSampleBufferGetTotalSampleSize(encodedSample)

        if isKeyframe(encodedSample) {
            keyframeIndices.append(deque.count - 1)
        }

        evictIfNeeded()
    }

    public func samples(last seconds: TimeInterval) -> [CMSampleBuffer] {
        lock.lock()
        defer { lock.unlock() }

        guard !deque.isEmpty else { return [] }
        guard !keyframeIndices.isEmpty else { return Array(deque) }

        let newestPTS = presentationTimeStamp(of: deque.last!)
        let cutoffPTS = newestPTS - seconds

        var resultIndex = 0
        if let firstKeyframeIndex = keyframeIndices.first {
            let firstPTS = presentationTimeStamp(of: deque[firstKeyframeIndex])
            if firstPTS > cutoffPTS {
                resultIndex = firstKeyframeIndex
            } else {
                var low = 0
                var high = keyframeIndices.count - 1
                var bestIndex = firstKeyframeIndex
                while low <= high {
                    let mid = (low + high) / 2
                    let idx = keyframeIndices[mid]
                    let pts = presentationTimeStamp(of: deque[idx])
                    if pts <= cutoffPTS {
                        bestIndex = idx
                        low = mid + 1
                    } else {
                        high = mid - 1
                    }
                }
                resultIndex = bestIndex
            }
        }

        return Array(deque[resultIndex...])
    }

    /// Frames from the keyframe at or before `startPTS` to the newest one: the
    /// smallest decodable run that covers everything from `startPTS` on. When
    /// the buffer starts after `startPTS`, it returns the whole buffer.
    public func samples(coveringFrom startPTS: Double) -> [CMSampleBuffer] {
        lock.lock()
        defer { lock.unlock() }

        guard !deque.isEmpty else { return [] }
        guard !keyframeIndices.isEmpty else { return Array(deque) }

        var resultIndex = keyframeIndices[0]
        var low = 0
        var high = keyframeIndices.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let index = keyframeIndices[mid]
            if presentationTimeStamp(of: deque[index]) <= startPTS {
                resultIndex = index
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return Array(deque[resultIndex...])
    }

    /// Presentation time of the oldest buffered frame, or nil when empty.
    public var oldestPTS: Double? {
        lock.lock()
        defer { lock.unlock() }
        return deque.first.map(presentationTimeStamp(of:))
    }

    /// When the newest buffered frame stops being shown (its presentation
    /// time plus duration), or nil when empty.
    public var newestEndPTS: Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let newest = deque.last else { return nil }
        let duration = CMSampleBufferGetDuration(newest)
        return presentationTimeStamp(of: newest) + (duration.isNumeric ? max(duration.seconds, 0) : 0)
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        deque.removeAll()
        keyframeIndices.removeAll()
        _currentMemoryBytes = 0
    }

    public var currentMemoryBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return _currentMemoryBytes
    }

    public var duration: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        guard let oldest = deque.first, let newest = deque.last else { return 0 }
        let oldestPTS = presentationTimeStamp(of: oldest)
        let newestPTS = presentationTimeStamp(of: newest)
        return max(0, newestPTS - oldestPTS)
    }

    public var keyframeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return keyframeIndices.count
    }

    public var totalSampleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return deque.count
    }

    /// Evicts old GOPs down to `maxSeconds`, keeping at least that much
    /// (see `timeCap`). Returns the number of bytes freed.
    @discardableResult
    public func trimToDuration(maxSeconds: TimeInterval) -> Int {
        lock.lock()
        defer { lock.unlock() }

        let startingBytes = _currentMemoryBytes
        while true {
            guard let oldest = deque.first, let newest = deque.last else { break }
            let duration = presentationTimeStamp(of: newest) - presentationTimeStamp(of: oldest)
            guard duration > maxSeconds else { break }
            guard evictOldestGOP(keepingAtLeast: maxSeconds) else { break }
        }
        return max(0, startingBytes - _currentMemoryBytes)
    }

    // Eviction only ever drops whole GOPs so the buffer always starts at a
    // keyframe. While fewer than two keyframes are buffered (one GOP larger
    // than the cap, or no keyframe yet) nothing can be evicted, so both loops
    // stop and let the buffer overshoot until the next keyframe arrives.
    // Spinning instead would hang the capture thread while holding `lock`.
    private func evictIfNeeded() {
        while true {
            guard let oldest = deque.first, let newest = deque.last else { break }
            let duration = presentationTimeStamp(of: newest) - presentationTimeStamp(of: oldest)
            if duration > _timeCap {
                guard evictOldestGOP(keepingAtLeast: _timeCap) else { break }
            } else if duration == 0 && deque.count > 1 && _currentMemoryBytes > _memoryCap / 2 {
                // PTS all equal — fall back to memory-pressure eviction at 50% cap
                guard evictOldestGOP() else { break }
            } else {
                break
            }
        }

        while _currentMemoryBytes > _memoryCap {
            guard deque.count > 1, evictOldestGOP() else { break }
        }
    }

    /// Drops the oldest GOP only if the footage left behind still spans
    /// `seconds`. Keyframes are not evenly spaced: the capture skips frames
    /// while the screen is still, and the encoder can only start a GOP on a
    /// frame it receives, so one GOP can cover many seconds. Dropping it
    /// whenever the buffer ran over would take the buffer well below the
    /// window, and it would read as filling again until it caught back up.
    private func evictOldestGOP(keepingAtLeast seconds: TimeInterval) -> Bool {
        guard keyframeIndices.count >= 2, let newest = deque.last else { return false }
        let remaining = presentationTimeStamp(of: newest)
            - presentationTimeStamp(of: deque[keyframeIndices[1]])
        guard remaining >= seconds else { return false }
        return evictOldestGOP()
    }

    /// Drops everything before the second buffered keyframe.
    /// Returns false when fewer than two keyframes are buffered and nothing was evicted.
    private func evictOldestGOP() -> Bool {
        guard keyframeIndices.count >= 2 else { return false }
        let secondKeyframeIndex = keyframeIndices[1]

        var bytesToRemove = 0
        for i in 0..<secondKeyframeIndex {
            bytesToRemove += CMSampleBufferGetTotalSampleSize(deque[i])
        }
        _currentMemoryBytes = max(0, _currentMemoryBytes - bytesToRemove)

        deque.removeFirst(secondKeyframeIndex)
        keyframeIndices.removeFirst()
        for i in keyframeIndices.indices {
            keyframeIndices[i] -= secondKeyframeIndex
        }
        return true
    }

    private func isKeyframe(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false),
              CFArrayGetCount(attachments) > 0 else {
            return true
        }
        let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFDictionary.self)
        let notSync = CFDictionaryGetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque())
        guard let notSync else { return true }
        return !CFBooleanGetValue(unsafeBitCast(notSync, to: CFBoolean.self))
    }

    private func presentationTimeStamp(of sampleBuffer: CMSampleBuffer) -> Double {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        return pts.isValid ? pts.seconds : 0
    }
}
