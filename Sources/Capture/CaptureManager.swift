@preconcurrency import ScreenCaptureKit
import CoreGraphics
import CoreMedia
import CoreVideo
import os.log

public struct CaptureConfig: Sendable {
    public let width: Int
    public let height: Int
    public let sourceWidth: Int
    public let sourceHeight: Int
    public let sourcePointPixelScale: Double
    public let sourcePixelWidth: Int
    public let sourcePixelHeight: Int
    public let fps: Int
}

public struct CaptureResolutionConfig: Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public actor CaptureManager {
    private static let screenPixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange

    // Pin capture to sRGB so it matches the BT.709 tags the encoder writes into
    // the MP4. Without this the stream is untagged and players guess, which
    // shows up as washed-out/desaturated clips on wide-gamut displays.
    private static let screenColorSpace = CGColorSpace.sRGB

    // Single-display state
    private var stream: SCStream?
    private nonisolated let delegate = CaptureDelegate()

    // Dual-display state
    private var stream1: SCStream?
    private var stream2: SCStream?
    private nonisolated let delegate1 = CaptureDelegate()
    private nonisolated let delegate2 = CaptureDelegate()

    private let videoQueue = DispatchQueue(label: "com.replaycap.video", qos: .userInteractive)
    private let secondaryVideoQueue = DispatchQueue(label: "com.replaycap.video.secondary", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "com.replaycap.audio", qos: .userInitiated)

    // Single-display config for restart
    private var currentFilter: SCContentFilter?
    private var currentConfiguration: SCStreamConfiguration?

    // Dual-display config for restart
    private var dualFilter1: SCContentFilter?
    private var dualFilter2: SCContentFilter?
    private var dualConfiguration1: SCStreamConfiguration?
    private var dualConfiguration2: SCStreamConfiguration?

    // Active display identities and fallback tracking
    public private(set) var capturedDisplayID: CGDirectDisplayID?
    public private(set) var capturedDisplayID1: CGDirectDisplayID?
    public private(set) var capturedDisplayID2: CGDirectDisplayID?
    public private(set) var isUsingFallbackDisplay: Bool = false
    public private(set) var isUsingFallbackDisplay1: Bool = false
    public private(set) var isUsingFallbackDisplay2: Bool = false
    /// False only when an include-only video filter currently matches zero
    /// running applications (e.g. Selected App mode before the app launches, or
    /// Active App mode on an empty desktop).
    public private(set) var expectsInitialVideoFrames: Bool = true

    private var isDualMode = false
    private var hasAudioStreamOutput = false
    private var userInitiatedStop = false
    private var currentFilterConfig: VideoContentFilterConfig = .fullDisplay
    private var lastActiveAppByDisplay: [CGDirectDisplayID: VideoAppIdentity] = [:]
    private var filterUpdateGeneration: UInt64 = 0

    private var interruptionHandler: (@Sendable (CaptureInterruption) -> Void)?
    private let logger = Logger(subsystem: "com.replaycap", category: "CaptureRecovery")

    public init() {}

    public nonisolated static var supportsHDRCapture: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    // Canonical HDR is portable across displays. Pin Rec.2020 HLG explicitly
    // so capture and the HEVC encoder agree even if Apple's preset changes.
    nonisolated static func makeStreamConfiguration(captureHDR: Bool, showsCursor: Bool) -> SCStreamConfiguration {
        if captureHDR && supportsHDRCapture {
            let config = SCStreamConfiguration(preset: .captureHDRStreamCanonicalDisplay)
            config.pixelFormat = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            config.colorSpaceName = CGColorSpace.itur_2100_HLG
            config.colorMatrix = kCVImageBufferYCbCrMatrix_ITU_R_2020
            config.showsCursor = showsCursor
            return config
        }
        let config = SCStreamConfiguration()
        config.showsCursor = showsCursor
        config.pixelFormat = screenPixelFormat
        config.colorSpaceName = screenColorSpace
        return config
    }

    nonisolated static func copyColorConfiguration(from source: SCStreamConfiguration, to destination: SCStreamConfiguration) {
        destination.captureDynamicRange = source.captureDynamicRange
        destination.pixelFormat = source.pixelFormat
        destination.colorSpaceName = source.colorSpaceName
        destination.colorMatrix = source.colorMatrix
    }

    // MARK: - SCK Configuration updates

    public func updateStreamConfiguration(
        fps: Int,
        queueDepth: Int,
        excludeOwnAppAudio: Bool,
        resolution: CaptureResolutionConfig? = nil
    ) async throws {
        guard !isDualMode else { return }
        guard let activeStream = stream, let currentConfig = currentConfiguration else {
            throw CaptureRestartError.missingConfiguration
        }

        let config = SCStreamConfiguration()
        config.width = resolution?.width ?? currentConfig.width
        config.height = resolution?.height ?? currentConfig.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.queueDepth = queueDepth
        Self.copyColorConfiguration(from: currentConfig, to: config)
        config.showsCursor = currentConfig.showsCursor
        config.capturesAudio = currentConfig.capturesAudio
        config.excludesCurrentProcessAudio = excludeOwnAppAudio

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            activeStream.updateConfiguration(config) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }

        self.currentConfiguration = config
    }

    public func updateDualStreamConfigurations(
        fps: Int,
        queueDepth: Int,
        excludeOwnAppAudio: Bool,
        resolution1: CaptureResolutionConfig? = nil,
        resolution2: CaptureResolutionConfig? = nil
    ) async throws {
        guard isDualMode else { return }
        guard let activeStream1 = stream1,
              let activeStream2 = stream2,
              let currentConfig1 = dualConfiguration1,
              let currentConfig2 = dualConfiguration2 else {
            throw CaptureRestartError.missingConfiguration
        }

        let config1 = SCStreamConfiguration()
        config1.width = resolution1?.width ?? currentConfig1.width
        config1.height = resolution1?.height ?? currentConfig1.height
        config1.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config1.queueDepth = queueDepth
        Self.copyColorConfiguration(from: currentConfig1, to: config1)
        config1.showsCursor = currentConfig1.showsCursor
        config1.capturesAudio = currentConfig1.capturesAudio
        config1.excludesCurrentProcessAudio = excludeOwnAppAudio

        let config2 = SCStreamConfiguration()
        config2.width = resolution2?.width ?? currentConfig2.width
        config2.height = resolution2?.height ?? currentConfig2.height
        config2.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config2.queueDepth = queueDepth
        Self.copyColorConfiguration(from: currentConfig2, to: config2)
        config2.showsCursor = currentConfig2.showsCursor
        config2.capturesAudio = currentConfig2.capturesAudio
        config2.excludesCurrentProcessAudio = excludeOwnAppAudio

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            activeStream1.updateConfiguration(config1) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            activeStream2.updateConfiguration(config2) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }

        self.dualConfiguration1 = config1
        self.dualConfiguration2 = config2
    }

    public func updateCursorVisibility(_ showsCursor: Bool) async throws {
        if isDualMode {
            guard let activeStream1 = stream1,
                  let activeStream2 = stream2,
                  let currentConfig1 = dualConfiguration1,
                  let currentConfig2 = dualConfiguration2 else {
                throw CaptureRestartError.missingConfiguration
            }

            let config1 = Self.rebuiltConfiguration(from: currentConfig1, showsCursor: showsCursor)
            let config2 = Self.rebuiltConfiguration(from: currentConfig2, showsCursor: showsCursor)

            try await applyConfiguration(config1, to: activeStream1)
            try await applyConfiguration(config2, to: activeStream2)

            self.dualConfiguration1 = config1
            self.dualConfiguration2 = config2
        } else {
            guard let activeStream = stream, let currentConfig = currentConfiguration else {
                throw CaptureRestartError.missingConfiguration
            }

            let config = Self.rebuiltConfiguration(from: currentConfig, showsCursor: showsCursor)

            try await applyConfiguration(config, to: activeStream)

            self.currentConfiguration = config
        }
    }

    private nonisolated static func rebuiltConfiguration(
        from source: SCStreamConfiguration,
        showsCursor: Bool
    ) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = source.width
        config.height = source.height
        config.minimumFrameInterval = source.minimumFrameInterval
        config.queueDepth = source.queueDepth
        copyColorConfiguration(from: source, to: config)
        config.showsCursor = showsCursor
        config.capturesAudio = source.capturesAudio
        config.excludesCurrentProcessAudio = source.excludesCurrentProcessAudio
        return config
    }

    private func applyConfiguration(_ config: SCStreamConfiguration, to stream: SCStream) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            stream.updateConfiguration(config) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    public func updateContentFilter(_ config: VideoContentFilterConfig) async throws {
        currentFilterConfig = config
        if config.mode != .activeApp {
            lastActiveAppByDisplay.removeAll()
        }

        filterUpdateGeneration &+= 1
        let generation = filterUpdateGeneration

        if isDualMode {
            guard let activeStream1 = stream1,
                  let activeStream2 = stream2,
                  let displayID1 = capturedDisplayID1,
                  let displayID2 = capturedDisplayID2 else {
                throw CaptureRestartError.missingConfiguration
            }

            let content = try await shareableContent(for: config)
            guard generation == filterUpdateGeneration, isDualMode else { return }

            guard let display1 = content.displays.first(where: { CGDirectDisplayID($0.displayID) == displayID1 }),
                  let display2 = content.displays.first(where: { CGDirectDisplayID($0.displayID) == displayID2 }) else {
                throw CaptureError.noDisplay
            }

            let activationKinds = await MainActor.run { VideoContentFilterBuilder.currentActivationKinds() }
            guard generation == filterUpdateGeneration, isDualMode else { return }

            let built1 = VideoContentFilterBuilder.makeFilter(
                for: display1,
                content: content,
                activationKinds: activationKinds,
                config: config,
                lastActiveApp: lastActiveAppByDisplay[displayID1]
            )
            let built2 = VideoContentFilterBuilder.makeFilter(
                for: display2,
                content: content,
                activationKinds: activationKinds,
                config: config,
                lastActiveApp: lastActiveAppByDisplay[displayID2]
            )

            try await activeStream1.updateContentFilter(built1.filter)
            try await activeStream2.updateContentFilter(built2.filter)

            guard generation == filterUpdateGeneration, isDualMode else { return }
            self.dualFilter1 = built1.filter
            self.dualFilter2 = built2.filter
            self.expectsInitialVideoFrames = built1.expectsVideoFrames
            if config.mode == .activeApp {
                self.lastActiveAppByDisplay[displayID1] = built1.resolvedActiveApp
                self.lastActiveAppByDisplay[displayID2] = built2.resolvedActiveApp
            }
        } else {
            guard let activeStream = stream,
                  let displayID = capturedDisplayID else {
                throw CaptureRestartError.missingConfiguration
            }

            let content = try await shareableContent(for: config)
            guard generation == filterUpdateGeneration, !isDualMode else { return }

            guard let display = content.displays.first(where: { CGDirectDisplayID($0.displayID) == displayID }) else {
                throw CaptureError.noDisplay
            }

            let activationKinds = await MainActor.run { VideoContentFilterBuilder.currentActivationKinds() }
            guard generation == filterUpdateGeneration, !isDualMode else { return }

            let built = VideoContentFilterBuilder.makeFilter(
                for: display,
                content: content,
                activationKinds: activationKinds,
                config: config,
                lastActiveApp: lastActiveAppByDisplay[displayID]
            )

            try await activeStream.updateContentFilter(built.filter)

            guard generation == filterUpdateGeneration, !isDualMode else { return }
            self.currentFilter = built.filter
            self.expectsInitialVideoFrames = built.expectsVideoFrames
            if config.mode == .activeApp {
                self.lastActiveAppByDisplay[displayID] = built.resolvedActiveApp
            }
        }
    }

    private func shareableContent(for config: VideoContentFilterConfig) async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: config.mode == .fullDisplay
        )
    }

    public func updateAudioCapture(
        captureAudio: Bool,
        excludeOwnAppAudio: Bool
    ) async throws {
        if isDualMode {
            guard let activeStream1 = stream1,
                  let activeStream2 = stream2,
                  let currentConfig1 = dualConfiguration1,
                  let currentConfig2 = dualConfiguration2 else {
                throw CaptureRestartError.missingConfiguration
            }

            delegate1.setAcceptsAudio(captureAudio)
            if captureAudio && !hasAudioStreamOutput {
                do {
                    try activeStream1.addStreamOutput(delegate1, type: .audio, sampleHandlerQueue: audioQueue)
                } catch {
                    logger.error("Failed to add audio stream output: \(String(describing: error), privacy: .public)")
                }
                hasAudioStreamOutput = true
            } else if !captureAudio && hasAudioStreamOutput {
                do {
                    try activeStream1.removeStreamOutput(delegate1, type: .audio)
                } catch {
                    logger.error("Failed to remove audio stream output: \(String(describing: error), privacy: .public)")
                }
                hasAudioStreamOutput = false
            }

            let config1 = SCStreamConfiguration()
            config1.width = currentConfig1.width
            config1.height = currentConfig1.height
            config1.minimumFrameInterval = currentConfig1.minimumFrameInterval
            config1.queueDepth = currentConfig1.queueDepth
            Self.copyColorConfiguration(from: currentConfig1, to: config1)
            config1.showsCursor = currentConfig1.showsCursor
            config1.capturesAudio = captureAudio
            config1.excludesCurrentProcessAudio = excludeOwnAppAudio

            let config2 = SCStreamConfiguration()
            config2.width = currentConfig2.width
            config2.height = currentConfig2.height
            config2.minimumFrameInterval = currentConfig2.minimumFrameInterval
            config2.queueDepth = currentConfig2.queueDepth
            Self.copyColorConfiguration(from: currentConfig2, to: config2)
            config2.showsCursor = currentConfig2.showsCursor
            config2.capturesAudio = false
            config2.excludesCurrentProcessAudio = excludeOwnAppAudio

            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                activeStream1.updateConfiguration(config1) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                activeStream2.updateConfiguration(config2) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }

            self.dualConfiguration1 = config1
            self.dualConfiguration2 = config2
        } else {
            guard let activeStream = stream, let currentConfig = currentConfiguration else {
                throw CaptureRestartError.missingConfiguration
            }

            delegate.setAcceptsAudio(captureAudio)
            if captureAudio && !hasAudioStreamOutput {
                do {
                    try activeStream.addStreamOutput(delegate, type: .audio, sampleHandlerQueue: audioQueue)
                } catch {
                    logger.error("Failed to add audio stream output: \(String(describing: error), privacy: .public)")
                }
                hasAudioStreamOutput = true
            } else if !captureAudio && hasAudioStreamOutput {
                do {
                    try activeStream.removeStreamOutput(delegate, type: .audio)
                } catch {
                    logger.error("Failed to remove audio stream output: \(String(describing: error), privacy: .public)")
                }
                hasAudioStreamOutput = false
            }

            let config = SCStreamConfiguration()
            config.width = currentConfig.width
            config.height = currentConfig.height
            config.minimumFrameInterval = currentConfig.minimumFrameInterval
            config.queueDepth = currentConfig.queueDepth
            Self.copyColorConfiguration(from: currentConfig, to: config)
            config.showsCursor = currentConfig.showsCursor
            config.capturesAudio = captureAudio
            config.excludesCurrentProcessAudio = excludeOwnAppAudio

            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                activeStream.updateConfiguration(config) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }

            self.currentConfiguration = config
        }
    }

    // MARK: - Single-display handlers (backward compatible)

    public func setVideoHandler(_ handler: @escaping @Sendable (CMSampleBuffer) -> Void) {
        delegate.setVideoHandler(handler)
    }

    public func setAudioHandler(_ handler: @escaping @Sendable (CMSampleBuffer) -> Void) {
        delegate.setAudioHandler(handler)
    }

    // MARK: - Dual-display handlers

    public func setVideoHandler1(_ handler: @escaping @Sendable (CMSampleBuffer) -> Void) {
        delegate1.setVideoHandler(handler)
    }

    public func setVideoHandler2(_ handler: @escaping @Sendable (CMSampleBuffer) -> Void) {
        delegate2.setVideoHandler(handler)
    }

    public func setAudioHandler1(_ handler: @escaping @Sendable (CMSampleBuffer) -> Void) {
        delegate1.setAudioHandler(handler)
    }

    // MARK: - Stats

    public nonisolated func captureStats() -> CaptureStats {
        delegate.snapshot()
    }

    public nonisolated func captureStats1() -> CaptureStats {
        delegate1.snapshot()
    }

    // MARK: - Interruption handler

    public func setInterruptionHandler(
        _ handler: @escaping @Sendable (CaptureInterruption) -> Void
    ) {
        interruptionHandler = handler
    }

    public func activateDelegateCallbacks() {
        delegate.setStreamStoppedHandler { [weak self] error in
            guard let self else { return }
            Task {
                await self.handleStreamStopped(error: error)
            }
        }
        delegate1.setStreamStoppedHandler { [weak self] error in
            guard let self else { return }
            Task {
                await self.handleStreamStopped(error: error)
            }
        }
        delegate2.setStreamStoppedHandler { [weak self] error in
            guard let self else { return }
            Task {
                await self.handleStreamStopped(error: error)
            }
        }
    }

    // MARK: - Start single display

    @discardableResult
    public func start(
        interactivePermissionPrompt: Bool = true,
        captureDisplayID: String? = nil,
        captureDisplayPriorities: [String]? = nil,
        fps: Int,
        queueDepth: Int,
        outputWidth: Int? = nil,
        outputHeight: Int? = nil,
        excludeOwnAppAudio: Bool = false,
        captureAudio: Bool = true,
        captureHDR: Bool = false,
        showsCursor: Bool = true,
        contentFilterConfig: VideoContentFilterConfig = .fullDisplay
    ) async throws -> CaptureConfig {
        delegate.resetStats()
        let permissions = CapturePermissions()
        let permissionContent = try await permissions.requestAccess(interactive: interactivePermissionPrompt)
        let content: SCShareableContent
        if contentFilterConfig.mode == .fullDisplay {
            content = permissionContent
        } else {
            content = (try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)) ?? permissionContent
        }

        let availableIDs = content.displays.map { CGDirectDisplayID($0.displayID) }
        let priorities: [String]
        if let captureDisplayPriorities, !captureDisplayPriorities.isEmpty {
            priorities = captureDisplayPriorities.filter { !$0.isEmpty }
        } else if let captureDisplayID, !captureDisplayID.isEmpty {
            priorities = [captureDisplayID]
        } else {
            priorities = []
        }

        let priorityResult = DisplayIdentity.resolvePriority(in: priorities, among: availableIDs)
        let resolvedID = priorityResult?.displayID
            ?? (captureDisplayID.flatMap { DisplayIdentity.resolve($0, among: availableIDs) })
        let selectedDisplay = resolvedID.flatMap { targetID in
            content.displays.first { CGDirectDisplayID($0.displayID) == targetID }
        }

        let usingFallback: Bool
        if !priorities.isEmpty {
            usingFallback = (priorityResult == nil || !priorityResult!.isTopPriority || selectedDisplay == nil)
        } else if let captureDisplayID, !captureDisplayID.isEmpty {
            usingFallback = (selectedDisplay == nil)
        } else {
            usingFallback = false
        }
        guard let display = selectedDisplay ?? content.displays.first else {
            throw CaptureError.noDisplay
        }

        let displayID = CGDirectDisplayID(display.displayID)
        let activationKinds: [pid_t: AppActivationKind] = contentFilterConfig.mode == .fullDisplay
            ? [:]
            : await MainActor.run { VideoContentFilterBuilder.currentActivationKinds() }
        let builtFilter = VideoContentFilterBuilder.makeFilter(
            for: display,
            content: content,
            activationKinds: activationKinds,
            config: contentFilterConfig,
            lastActiveApp: nil
        )
        let filter = builtFilter.filter
        let pointPixelScale = max(Double(filter.pointPixelScale), 1.0)
        let displayMode = CGDisplayCopyDisplayMode(displayID)
        let pixelWidth = max(CGDisplayPixelsWide(displayID), displayMode?.pixelWidth ?? 0)
        let pixelHeight = max(CGDisplayPixelsHigh(displayID), displayMode?.pixelHeight ?? 0)

        let captureWidth = outputWidth ?? Int(display.width)
        let captureHeight = outputHeight ?? Int(display.height)

        let config = Self.makeStreamConfiguration(captureHDR: captureHDR, showsCursor: showsCursor)
        config.width = captureWidth
        config.height = captureHeight
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.queueDepth = queueDepth
        config.capturesAudio = captureAudio
        config.excludesCurrentProcessAudio = excludeOwnAppAudio

        delegate.setAcceptsAudio(captureAudio)
        let newStream = SCStream(filter: filter, configuration: config, delegate: delegate)
        try newStream.addStreamOutput(delegate, type: .screen, sampleHandlerQueue: videoQueue)
        if captureAudio {
            try newStream.addStreamOutput(delegate, type: .audio, sampleHandlerQueue: audioQueue)
        }
        try await newStream.startCapture()

        userInitiatedStop = false
        isDualMode = false
        hasAudioStreamOutput = captureAudio
        currentFilterConfig = contentFilterConfig
        lastActiveAppByDisplay = builtFilter.resolvedActiveApp.map { [displayID: $0] } ?? [:]
        filterUpdateGeneration &+= 1
        currentFilter = filter
        currentConfiguration = config
        self.stream = newStream
        self.capturedDisplayID = displayID
        self.isUsingFallbackDisplay = usingFallback
        self.expectsInitialVideoFrames = builtFilter.expectsVideoFrames

        return CaptureConfig(
            width: captureWidth,
            height: captureHeight,
            sourceWidth: Int(display.width),
            sourceHeight: Int(display.height),
            sourcePointPixelScale: pointPixelScale,
            sourcePixelWidth: pixelWidth,
            sourcePixelHeight: pixelHeight,
            fps: fps
        )
    }

    // MARK: - Start dual display

    @discardableResult
    public func startDual(
        interactivePermissionPrompt: Bool = true,
        captureDisplayID1: String? = nil,
        captureDisplayID2: String? = nil,
        fps: Int,
        queueDepth: Int,
        outputWidth1: Int? = nil,
        outputHeight1: Int? = nil,
        outputWidth2: Int? = nil,
        outputHeight2: Int? = nil,
        excludeOwnAppAudio: Bool = false,
        captureAudio: Bool = true,
        captureHDR: Bool = false,
        showsCursor: Bool = true,
        contentFilterConfig: VideoContentFilterConfig = .fullDisplay
    ) async throws -> (config1: CaptureConfig, config2: CaptureConfig) {
        delegate1.resetStats()
        delegate2.resetStats()
        let permissions = CapturePermissions()
        let permissionContent = try await permissions.requestAccess(interactive: interactivePermissionPrompt)
        let content: SCShareableContent
        if contentFilterConfig.mode == .fullDisplay {
            content = permissionContent
        } else {
            content = (try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)) ?? permissionContent
        }

        let displays = content.displays
        guard displays.count >= 2 else {
            throw CaptureError.notEnoughDisplays
        }

        let availableIDs = displays.map { CGDirectDisplayID($0.displayID) }
        let resolvedID1 = captureDisplayID1.flatMap { DisplayIdentity.resolve($0, among: availableIDs) }
        let selectedDisplay1 = resolvedID1.flatMap { targetID in
            displays.first { CGDirectDisplayID($0.displayID) == targetID }
        }
        let usingFallback1 = (captureDisplayID1 != nil && !captureDisplayID1!.isEmpty && selectedDisplay1 == nil)
        let resolvedDisplay1 = selectedDisplay1 ?? displays.first

        let remainingDisplays = displays.filter { $0.displayID != resolvedDisplay1?.displayID }
        let remainingIDs = remainingDisplays.map { CGDirectDisplayID($0.displayID) }
        let resolvedID2 = captureDisplayID2.flatMap { DisplayIdentity.resolve($0, among: remainingIDs) }
        let selectedDisplay2 = resolvedID2.flatMap { targetID in
            remainingDisplays.first { CGDirectDisplayID($0.displayID) == targetID }
        }
        let usingFallback2 = (captureDisplayID2 != nil && !captureDisplayID2!.isEmpty && selectedDisplay2 == nil)
        let resolvedDisplay2 = selectedDisplay2 ?? remainingDisplays.first

        guard let display1 = resolvedDisplay1, let display2 = resolvedDisplay2 else {
            throw CaptureError.noDisplay
        }

        if display1.displayID == display2.displayID {
            throw CaptureError.sameDisplay
        }

        let displayID1 = CGDirectDisplayID(display1.displayID)
        let displayID2 = CGDirectDisplayID(display2.displayID)
        let activationKinds: [pid_t: AppActivationKind] = contentFilterConfig.mode == .fullDisplay
            ? [:]
            : await MainActor.run { VideoContentFilterBuilder.currentActivationKinds() }
        let built1 = VideoContentFilterBuilder.makeFilter(
            for: display1,
            content: content,
            activationKinds: activationKinds,
            config: contentFilterConfig,
            lastActiveApp: nil
        )
        let built2 = VideoContentFilterBuilder.makeFilter(
            for: display2,
            content: content,
            activationKinds: activationKinds,
            config: contentFilterConfig,
            lastActiveApp: nil
        )
        let filter1 = built1.filter
        let filter2 = built2.filter
        let pointPixelScale1 = max(Double(filter1.pointPixelScale), 1.0)
        let pointPixelScale2 = max(Double(filter2.pointPixelScale), 1.0)
        let displayMode1 = CGDisplayCopyDisplayMode(displayID1)
        let displayMode2 = CGDisplayCopyDisplayMode(displayID2)
        let pixelWidth1 = max(CGDisplayPixelsWide(displayID1), displayMode1?.pixelWidth ?? 0)
        let pixelHeight1 = max(CGDisplayPixelsHigh(displayID1), displayMode1?.pixelHeight ?? 0)
        let pixelWidth2 = max(CGDisplayPixelsWide(displayID2), displayMode2?.pixelWidth ?? 0)
        let pixelHeight2 = max(CGDisplayPixelsHigh(displayID2), displayMode2?.pixelHeight ?? 0)

        let capWidth1 = outputWidth1 ?? Int(display1.width)
        let capHeight1 = outputHeight1 ?? Int(display1.height)
        let capWidth2 = outputWidth2 ?? Int(display2.width)
        let capHeight2 = outputHeight2 ?? Int(display2.height)

        let config1 = Self.makeStreamConfiguration(captureHDR: captureHDR, showsCursor: showsCursor)
        config1.width = capWidth1
        config1.height = capHeight1
        config1.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config1.queueDepth = queueDepth
        config1.capturesAudio = captureAudio
        config1.excludesCurrentProcessAudio = excludeOwnAppAudio

        let config2 = Self.makeStreamConfiguration(captureHDR: captureHDR, showsCursor: showsCursor)
        config2.width = capWidth2
        config2.height = capHeight2
        config2.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config2.queueDepth = queueDepth
        config2.capturesAudio = false
        config2.excludesCurrentProcessAudio = excludeOwnAppAudio

        delegate1.setAcceptsAudio(captureAudio)
        delegate2.setAcceptsAudio(false)
        let newStream1 = SCStream(filter: filter1, configuration: config1, delegate: delegate1)
        try newStream1.addStreamOutput(delegate1, type: .screen, sampleHandlerQueue: videoQueue)
        if captureAudio {
            try newStream1.addStreamOutput(delegate1, type: .audio, sampleHandlerQueue: audioQueue)
        }

        let newStream2 = SCStream(filter: filter2, configuration: config2, delegate: delegate2)
        try newStream2.addStreamOutput(delegate2, type: .screen, sampleHandlerQueue: secondaryVideoQueue)

        try await startDualStreams(newStream1, newStream2)

        userInitiatedStop = false
        isDualMode = true
        hasAudioStreamOutput = captureAudio
        currentFilterConfig = contentFilterConfig
        var activeByDisplay: [CGDirectDisplayID: VideoAppIdentity] = [:]
        if let app1 = built1.resolvedActiveApp { activeByDisplay[displayID1] = app1 }
        if let app2 = built2.resolvedActiveApp { activeByDisplay[displayID2] = app2 }
        lastActiveAppByDisplay = activeByDisplay
        filterUpdateGeneration &+= 1
        dualFilter1 = filter1
        dualFilter2 = filter2
        dualConfiguration1 = config1
        dualConfiguration2 = config2
        self.stream1 = newStream1
        self.stream2 = newStream2
        self.capturedDisplayID1 = displayID1
        self.capturedDisplayID2 = displayID2
        self.isUsingFallbackDisplay1 = usingFallback1
        self.isUsingFallbackDisplay2 = usingFallback2
        self.expectsInitialVideoFrames = built1.expectsVideoFrames

        return (
            config1: CaptureConfig(
                width: capWidth1,
                height: capHeight1,
                sourceWidth: Int(display1.width),
                sourceHeight: Int(display1.height),
                sourcePointPixelScale: pointPixelScale1,
                sourcePixelWidth: pixelWidth1,
                sourcePixelHeight: pixelHeight1,
                fps: fps
            ),
            config2: CaptureConfig(
                width: capWidth2,
                height: capHeight2,
                sourceWidth: Int(display2.width),
                sourceHeight: Int(display2.height),
                sourcePointPixelScale: pointPixelScale2,
                sourcePixelWidth: pixelWidth2,
                sourcePixelHeight: pixelHeight2,
                fps: fps
            )
        )
    }

    // MARK: - Stop capture

    public func stop() async {
        await performStop(requestStreamStop: true)
    }

    private func performStop(requestStreamStop: Bool = true) async {
        userInitiatedStop = true

        if isDualMode {
            if requestStreamStop {
                try? await stream1?.stopCapture()
                try? await stream2?.stopCapture()
            }
            stream1 = nil
            stream2 = nil
            dualFilter1 = nil
            dualFilter2 = nil
            dualConfiguration1 = nil
            dualConfiguration2 = nil
        } else {
            if requestStreamStop {
                try? await stream?.stopCapture()
            }
            stream = nil
            currentFilter = nil
            currentConfiguration = nil
        }

        isDualMode = false
        hasAudioStreamOutput = false
        userInitiatedStop = false
        currentFilterConfig = .fullDisplay
        lastActiveAppByDisplay.removeAll()
        filterUpdateGeneration &+= 1
        capturedDisplayID = nil
        capturedDisplayID1 = nil
        capturedDisplayID2 = nil
        isUsingFallbackDisplay = false
        isUsingFallbackDisplay1 = false
        isUsingFallbackDisplay2 = false
        expectsInitialVideoFrames = true
        delegate.resetStats()
        delegate1.resetStats()
        delegate2.resetStats()
    }

    // MARK: - Stream stopped handler

    private func handleStreamStopped(error: Error) async {
        guard !userInitiatedStop else {
            return
        }
        guard stream != nil || stream1 != nil || stream2 != nil else {
            return
        }

        let nsError = error as NSError
        let isSystemStopped = CaptureInterruptionClassifier.isSystemStoppedStream(error)
        logger.error(
            "ScreenCaptureKit stream stopped domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public) systemStopped=\(isSystemStopped, privacy: .public) description=\(nsError.localizedDescription, privacy: .public)"
        )
        if isSystemStopped {
            interruptionHandler?(.systemStopped)
            await performStop(requestStreamStop: false)
            return
        }

        let message = nsError.localizedDescription.lowercased()
        if message.contains("permission") || message.contains("denied") {
            interruptionHandler?(.permissionRevoked)
        } else if message.contains("display") || message.contains("disconnected") {
            interruptionHandler?(.displayDisconnected)
        } else {
            interruptionHandler?(.stopped(nsError.localizedDescription))
        }

        // The delegate callback means the single stream is already stopped;
        // asking ScreenCaptureKit to stop it again produces
        // attemptToStopStreamState (-3808). Dual mode still needs to stop the
        // other stream if only one display stream failed.
        await performStop(requestStreamStop: isDualMode)
    }

    private func startDualStreams(_ firstStream: SCStream, _ secondStream: SCStream) async throws {
        do {
            try await firstStream.startCapture()
            try await secondStream.startCapture()
        } catch {
            try? await secondStream.stopCapture()
            try? await firstStream.stopCapture()
            throw error
        }
    }

}

public enum CaptureInterruption: Sendable {
    case systemStopped
    case permissionRevoked
    case displayDisconnected
    case stopped(String)
}

public enum CaptureRestartError: Error {
    case missingConfiguration
}

public enum CaptureError: Error {
    case noDisplay
    case notEnoughDisplays
    case sameDisplay
}
