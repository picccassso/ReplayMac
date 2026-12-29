import AVFoundation
import AppKit
import Capture
import CoreGraphics
import Defaults
import Localization
@preconcurrency import ScreenCaptureKit

extension SettingsView {
    func loadMicrophones() {
        let discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )

        microphones = discoverySession.devices.map {
            MicrophoneOption(id: $0.uniqueID, name: $0.localizedName)
        }

        if microphones.isEmpty {
            microphoneID = ""
        } else if !microphones.contains(where: { $0.id == microphoneID }) {
            microphoneID = microphones[0].id
        }
    }

    /// macOS hides video devices until camera access is granted, so the list is
    /// only enumerated when authorized. A saved camera that is no longer present
    /// falls back to the system default ("").
    func loadCameras() {
        guard CameraCapture.authorizationStatus() == .authorized else {
            cameras = []
            return
        }

        cameras = CameraCapture.availableDevices().map {
            CameraOption(id: $0.uniqueID, name: $0.localizedName, isContinuityCamera: $0.isContinuityCamera)
        }

        if !cameraDeviceID.isEmpty && !cameras.contains(where: { $0.id == cameraDeviceID }) {
            cameraDeviceID = ""
        }
    }

    var cameraAccessNotDetermined: Bool {
        CameraCapture.authorizationStatus() == .notDetermined
    }

    var cameraAccessDenied: Bool {
        CameraCapture.authorizationStatus() == .denied
    }

    /// Just-in-time permission prompt: shown from the "Grant Camera Access…"
    /// button only — never at launch, never polled.
    func requestCameraAccess() async {
        _ = await CameraCapture.requestAccess()
        loadCameras()
    }

    func refreshAudioApplicationsAfterWorkspaceChange() {
        Task {
            await loadAudioApplications()
            try? await Task.sleep(for: .milliseconds(700))
            await loadAudioApplications()
        }
    }

    func loadDisplays() async {
        do {
            let shareableContent = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            await MainActor.run {
                let connected = shareableContent.displays.map { display -> DisplayOption in
                    let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
                    let pointPixelScale = max(Double(filter.pointPixelScale), 1.0)
                    let displayID = CGDirectDisplayID(display.displayID)
                    let displayMode = CGDisplayCopyDisplayMode(displayID)
                    let pixelWidth = max(CGDisplayPixelsWide(displayID), displayMode?.pixelWidth ?? 0)
                    let pixelHeight = max(CGDisplayPixelsHigh(displayID), displayMode?.pixelHeight ?? 0)

                    return DisplayOption(
                        id: DisplayIdentity.stableKey(for: displayID),
                        name: displayName(for: displayID, width: Int(display.width), height: Int(display.height)),
                        width: Int(display.width),
                        height: Int(display.height),
                        pointPixelScale: pointPixelScale,
                        pixelWidth: pixelWidth,
                        pixelHeight: pixelHeight,
                        isConnected: true
                    )
                }

                // A selection that isn't attached right now stays selected. Overwriting it
                // here is what used to lose the user's screen choice whenever a display ID
                // changed or an external monitor was slow to wake after login.
                migrateLegacyDisplaySelections(connected: connected)
                syncDisplayPriorities(connected: connected)
                displays = connected + placeholdersForDisconnectedSelections(connected: connected)
                displayLoadError = nil
                updateAudioApplications(from: shareableContent.applications)

                if captureDisplayID.isEmpty, let first = connected.first {
                    captureDisplayID = first.id
                }
                if captureDisplayID2.isEmpty,
                   let firstOther = connected.first(where: { $0.id != captureDisplayID }) {
                    captureDisplayID2 = firstOther.id
                }

                if !displays.isEmpty {
                    validateCaptureResolutionSelection()
                }
            }
        } catch {
            await MainActor.run {
                displays = []
                audioApplications = []
                displayLoadError = error.localizedDescription
            }
        }
    }

    /// Synchronizes the ordered display priorities list with connected displays.
    func syncDisplayPriorities(connected: [DisplayOption]) {
        var currentPriorities = captureDisplayPriorities.filter { !$0.isEmpty }

        if currentPriorities.isEmpty {
            if !captureDisplayID.isEmpty {
                currentPriorities.append(captureDisplayID)
            }
            for display in connected where !currentPriorities.contains(display.id) {
                currentPriorities.append(display.id)
            }
        } else {
            // Append any newly attached displays not already in the list
            for display in connected where !currentPriorities.contains(display.id) {
                currentPriorities.append(display.id)
            }
        }

        captureDisplayPriorities = currentPriorities
        if let top = currentPriorities.first {
            captureDisplayID = top
        }
    }

    /// Rewrite raw-`CGDirectDisplayID` selections saved by older builds into stable keys,
    /// while the display they point at is still attached to identify it.
    func migrateLegacyDisplaySelections(connected: [DisplayOption]) {
        guard !connected.isEmpty else { return }
        let online = DisplayIdentity.onlineDisplayIDs()

        if let migrated = DisplayIdentity.migratedKey(forLegacyValue: captureDisplayID, among: online) {
            captureDisplayID = migrated
        }
        if let migrated = DisplayIdentity.migratedKey(forLegacyValue: captureDisplayID2, among: online) {
            captureDisplayID2 = migrated
        }

        var migratedPriorities = captureDisplayPriorities
        var prioritiesChanged = false
        for (index, item) in migratedPriorities.enumerated() {
            if let migrated = DisplayIdentity.migratedKey(forLegacyValue: item, among: online) {
                migratedPriorities[index] = migrated
                prioritiesChanged = true
            }
        }
        if prioritiesChanged {
            captureDisplayPriorities = migratedPriorities
        }
    }

    /// Entries standing in for selected displays that aren't attached right now, so the
    /// picker keeps showing the user's choice instead of silently jumping to another screen.
    func placeholdersForDisconnectedSelections(connected: [DisplayOption]) -> [DisplayOption] {
        let online = DisplayIdentity.onlineDisplayIDs()
        let selections = (captureDisplayPriorities + [captureDisplayID, captureDisplayID2])
            .filter { selection in
                guard !selection.isEmpty else { return false }
                return DisplayIdentity.resolve(selection, among: online) == nil
            }

        return Array(Set(selections)).sorted().map { id in
            DisplayOption(
                id: id,
                name: String(localized: "Previously selected display (not connected)", bundle: .localization),
                width: 1920,
                height: 1080,
                pointPixelScale: 1,
                pixelWidth: 1920,
                pixelHeight: 1080,
                isConnected: false
            )
        }
    }

    func displayName(for displayID: CGDirectDisplayID, width: Int, height: Int) -> String {
        let localizedName = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == displayID
        }?.localizedName

        let displayNumber = Int(displayID)
        let label = localizedName ?? (CGDisplayIsBuiltin(displayID) != 0
            ? String(localized: "Built-in Display", bundle: .localization)
            : String(localized: "Display \(displayNumber)", bundle: .localization))
        return String(localized: "\(label) (\(width)x\(height) logical)", bundle: .localization)
    }

    func loadAudioApplications() async {
        do {
            let shareableContent = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            await MainActor.run {
                updateAudioApplications(from: shareableContent.applications)
            }
        } catch {
            await MainActor.run {
                audioApplications = []
            }
        }
    }

    func updateAudioApplications(from applications: [SCRunningApplication]) {
        let currentSelection = perAppAudioBundleID
        let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()
        var seen = Set<String>()
        audioApplications = applications
            .compactMap { app in
                let bundleID = app.bundleIdentifier
                let lower = bundleID.lowercased()
                guard !bundleID.isEmpty,
                      lower != ownBundleID,
                      seen.insert(lower).inserted else {
                    return nil
                }
                return AudioApplicationOption(
                    bundleID: bundleID,
                    name: app.applicationName.isEmpty ? bundleID : app.applicationName
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        if currentSelection.isEmpty || !audioApplications.contains(where: { $0.bundleID == currentSelection }) {
            perAppAudioBundleID = audioApplications.first?.bundleID ?? ""
        }
    }
}
