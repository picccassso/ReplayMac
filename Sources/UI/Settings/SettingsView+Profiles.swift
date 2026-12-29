import Capture
import Localization
import SwiftUI

extension SettingsView {
    var manageProfilesSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Manage Profiles", bundle: .localization)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                Spacer()
                Button(String(localized: "Done", bundle: .localization)) {
                    isPresentingManageProfiles = false
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            profilesTab
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 460, idealHeight: 540)
        .onAppear {
            loadCaptureProfiles()
        }
    }

    var profilesTab: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    TextField(String(localized: "Profile name", bundle: .localization), text: $newProfileName)
                    Button {
                        saveCurrentSettingsAsProfile()
                    } label: {
                        Label(String(localized: "Save Current", bundle: .localization), systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(AccentButtonStyle())
                    .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Toggle(String(localized: "Include current appearance theme", bundle: .localization), isOn: $includeThemeInProfile)
                    .help(String(localized: "Saves your active Atmosphere, color scheme, surface style, and accent colors into this profile so applying the profile switches the app's look too.", bundle: .localization))

                if AppSettings.isFeatureEnabled(.cameraOverlay) {
                    Toggle(String(localized: "Include camera overlay settings", bundle: .localization), isOn: $includeCameraInProfile)
                        .help(String(localized: "Saves the camera overlay toggle, camera, position, size, border, and resolution into this profile.", bundle: .localization))
                }
            } header: {
                Text("Create", bundle: .localization)
            }

            Section {
                if captureProfiles.isEmpty {
                    Text("No profiles saved yet.", bundle: .localization)
                        .foregroundStyle(AppTheme.textSecondary)
                } else {
                    List(selection: $selectedProfileID) {
                        ForEach(captureProfiles) { profile in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(profile.name)
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                Text(profile.summary)
                                    .font(.system(size: 12, weight: .regular, design: .rounded))
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(.vertical, 4)
                            .tag(profile.id)
                        }
                    }
                    .frame(minHeight: 180)
                }

                HStack {
                    Button {
                        applySelectedProfile()
                    } label: {
                        Label(String(localized: "Apply", bundle: .localization), systemImage: "checkmark.circle")
                    }
                    .disabled(selectedProfile == nil)

                    Button {
                        overwriteSelectedProfile()
                    } label: {
                        Label(String(localized: "Update From Current Settings", bundle: .localization), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(selectedProfile == nil)

                    Spacer()

                    Button(role: .destructive) {
                        deleteSelectedProfile()
                    } label: {
                        Label(String(localized: "Delete", bundle: .localization), systemImage: "trash")
                    }
                    .disabled(selectedProfile == nil)
                }
            } header: {
                Text("Saved Profiles", bundle: .localization)
            }

            if let selectedProfile {
                Section {
                    HStack(spacing: 8) {
                        TextField(String(localized: "Profile name", bundle: .localization), text: $selectedProfileNameDraft)
                        Button {
                            renameSelectedProfile()
                        } label: {
                            Label(String(localized: "Rename", bundle: .localization), systemImage: "pencil")
                        }
                        .disabled(!canRenameSelectedProfile)
                    }

                    ProfileDetailRow(label: String(localized: "Video", bundle: .localization), value: selectedProfile.videoDetail)
                    ProfileDetailRow(label: String(localized: "Capture", bundle: .localization), value: selectedProfile.captureDetail)
                    ProfileDetailRow(label: String(localized: "Audio", bundle: .localization), value: selectedProfile.audioDetail)
                    ProfileDetailRow(label: String(localized: "Camera", bundle: .localization), value: selectedProfile.cameraDetail)
                    ProfileDetailRow(label: String(localized: "Buffer", bundle: .localization), value: selectedProfile.bufferDetail)
                    if let themeSnapshot = selectedProfile.themeSnapshot {
                        ProfileDetailRow(label: String(localized: "Theme", bundle: .localization), value: themeSnapshot.summary)
                    }
                } header: {
                    Text("Selected Profile", bundle: .localization)
                }
            }

            if let profileErrorMessage {
                Section {
                    Label(profileErrorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: selectedProfileID) { _, _ in
            syncSelectedProfileNameDraft()
        }
        .onAppear {
            syncSelectedProfileNameDraft()
        }
    }

    var selectedProfile: CaptureProfile? {
        guard let selectedProfileID else { return nil }
        return captureProfiles.first { $0.id == selectedProfileID }
    }

    var canRenameSelectedProfile: Bool {
        guard let selectedProfile else { return false }
        let trimmed = selectedProfileNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != selectedProfile.name
    }

    func loadCaptureProfiles() {
        let profiles: [CaptureProfile]
        do {
            guard let data = captureProfilesJSON.data(using: .utf8) else {
                captureProfiles = []
                return
            }
            profiles = try JSONDecoder().decode([CaptureProfile].self, from: data)
        } catch {
            AppSettings.logger.error("Saved capture profiles could not be decoded: \(String(describing: error), privacy: .public)")
            // Without this the tab just looks empty, and saving a new profile
            // would quietly replace the ones that failed to load.
            profileErrorMessage = String(localized: "Could not read saved profiles: \(error.localizedDescription)", bundle: .localization)
            captureProfiles = []
            return
        }
        captureProfiles = migrateLegacyDisplayIDs(in: profiles).sorted { $0.updatedAt > $1.updatedAt }
        if let current = selectedProfileID, !captureProfiles.contains(where: { $0.id == current }) {
            selectedProfileID = captureProfiles.first?.id
        } else if selectedProfileID == nil {
            selectedProfileID = captureProfiles.first?.id
        }
        syncSelectedProfileNameDraft()
    }

    /// Profiles saved by older builds hold raw `CGDirectDisplayID`s; upgrade them so
    /// applying an old profile doesn't reintroduce an ID that stops matching later.
    /// Profiles referencing displays that aren't attached are left as they are.
    func migrateLegacyDisplayIDs(in profiles: [CaptureProfile]) -> [CaptureProfile] {
        let online = DisplayIdentity.onlineDisplayIDs()
        guard !online.isEmpty else { return profiles }

        var migrated = profiles
        var didChange = false
        for index in migrated.indices {
            if let key = DisplayIdentity.migratedKey(forLegacyValue: migrated[index].captureDisplayID, among: online) {
                migrated[index].captureDisplayID = key
                didChange = true
            }
            if let key = DisplayIdentity.migratedKey(forLegacyValue: migrated[index].captureDisplayID2, among: online) {
                migrated[index].captureDisplayID2 = key
                didChange = true
            }
            if let priorities = migrated[index].captureDisplayPriorities, !priorities.isEmpty {
                var updatedPriorities = priorities
                var prioritiesChanged = false
                for (pIdx, pKey) in priorities.enumerated() {
                    if let key = DisplayIdentity.migratedKey(forLegacyValue: pKey, among: online) {
                        updatedPriorities[pIdx] = key
                        prioritiesChanged = true
                    }
                }
                if prioritiesChanged {
                    migrated[index].captureDisplayPriorities = updatedPriorities
                    didChange = true
                }
            }
        }

        if didChange {
            captureProfiles = migrated
            persistCaptureProfiles()
        }
        return migrated
    }

    func persistCaptureProfiles() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(captureProfiles)
            captureProfilesJSON = String(decoding: data, as: UTF8.self)
            profileErrorMessage = nil
        } catch {
            profileErrorMessage = String(localized: "Could not save profiles: \(error.localizedDescription)", bundle: .localization)
        }
    }

    func saveCurrentSettingsAsProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        let profile = makeProfile(named: name, id: UUID(), createdAt: Date())
        captureProfiles.insert(profile, at: 0)
        selectedProfileID = profile.id
        selectedProfileNameDraft = profile.name
        newProfileName = ""
        persistCaptureProfiles()
    }

    func overwriteSelectedProfile() {
        guard let selectedProfile else { return }
        let replacement = makeProfile(
            named: selectedProfile.name,
            id: selectedProfile.id,
            createdAt: selectedProfile.createdAt
        )

        if let index = captureProfiles.firstIndex(where: { $0.id == selectedProfile.id }) {
            captureProfiles[index] = replacement
            captureProfiles.sort { $0.updatedAt > $1.updatedAt }
            selectedProfileID = replacement.id
            selectedProfileNameDraft = replacement.name
            persistCaptureProfiles()
        }
    }

    func renameSelectedProfile() {
        guard let selectedProfile else { return }
        let name = selectedProfileNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        if let index = captureProfiles.firstIndex(where: { $0.id == selectedProfile.id }) {
            captureProfiles[index].name = name
            captureProfiles[index].updatedAt = Date()
            captureProfiles.sort { $0.updatedAt > $1.updatedAt }
            selectedProfileID = selectedProfile.id
            selectedProfileNameDraft = name
            persistCaptureProfiles()
        }
    }

    func deleteSelectedProfile() {
        guard let selectedProfileID else { return }
        captureProfiles.removeAll { $0.id == selectedProfileID }
        self.selectedProfileID = captureProfiles.first?.id
        syncSelectedProfileNameDraft()
        persistCaptureProfiles()
    }

    func applySelectedProfile() {
        guard let profile = selectedProfile else { return }
        applyProfile(profile)
    }

    func applyProfile(_ profile: CaptureProfile) {
        selectedProfileID = profile.id
        beginApplyingQualityPreset()
        AppSettings.applyCaptureProfile(profile)
        bitrateSliderValue = profile.bitrateMbps
        finishApplyingQualityPresetOnNextRunLoop()
    }

    func makeProfile(named name: String, id: UUID, createdAt: Date) -> CaptureProfile {
        CaptureProfile(
            id: id,
            name: name,
            createdAt: createdAt,
            updatedAt: Date(),
            captureHDR: captureHDR,
            videoCodecRawValue: videoCodecRawValue,
            captureModeRawValue: captureModeRawValue,
            captureDisplayID: captureDisplayID,
            captureDisplayID2: captureDisplayID2,
            captureDisplayPriorities: captureDisplayPriorities,
            dualCaptureSaveModeRawValue: dualCaptureSaveModeRawValue,
            captureResolutionRawValue: captureResolutionRawValue,
            customCaptureWidth: customCaptureWidth,
            customCaptureHeight: customCaptureHeight,
            frameRate: frameRate,
            bitrateMbps: bitrateMbps,
            qualityPresetRawValue: qualityPresetRawValue,
            captureSystemAudio: captureSystemAudio,
            captureMicrophone: captureMicrophone,
            mergeAudioTracks: mergeAudioTracks,
            microphoneID: microphoneID,
            excludeOwnAppAudio: excludeOwnAppAudio,
            perAppAudioEnabled: perAppAudioEnabled,
            perAppAudioBundleID: perAppAudioBundleID,
            mutedAudioAppBundleIDs: mutedAudioAppBundleIDs,
            systemAudioVolume: systemAudioVolume,
            microphoneVolume: microphoneVolume,
            memoryCapMB: memoryCapMB,
            queueDepth: queueDepth,
            longBufferEnabled: longBufferEnabled,
            longBufferDurationMinutes: longBufferDurationMinutes,
            cameraOverlayEnabled: includeCameraInProfile ? cameraOverlayEnabled : nil,
            cameraDeviceID: includeCameraInProfile ? cameraDeviceID : nil,
            cameraPosition: includeCameraInProfile ? cameraPositionRawValue : nil,
            cameraSize: includeCameraInProfile ? cameraSizeRawValue : nil,
            cameraBorderEnabled: includeCameraInProfile ? cameraBorderEnabled : nil,
            cameraResolution: includeCameraInProfile ? cameraResolutionRawValue : nil,
            videoCaptureFilterModeRawValue: videoCaptureFilterModeRawValue,
            hideMenuBarInRecording: hideMenuBarInRecording,
            hideFloatingUtilityApps: hideFloatingUtilityApps,
            hiddenVideoAppBundleIDs: hiddenVideoAppBundleIDs,
            selectedVideoAppBundleID: selectedVideoAppBundleID,
            themeSnapshot: includeThemeInProfile ? AppSettings.currentThemeSnapshot() : nil
        )
    }

    func syncSelectedProfileNameDraft() {
        selectedProfileNameDraft = selectedProfile?.name ?? ""
        includeThemeInProfile = selectedProfile?.themeSnapshot != nil
        includeCameraInProfile = selectedProfile?.cameraOverlayEnabled != nil
    }
}

struct SettingsProfilesToolbarHost: View {
    let profiles: [CaptureProfile]
    let onApplyProfile: (CaptureProfile) -> Void
    let onManageProfiles: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if profiles.isEmpty {
                            Text("No saved profiles", bundle: .localization)
                        } else {
                            Section(String(localized: "Apply Profile", bundle: .localization)) {
                                ForEach(profiles) { profile in
                                    Toggle(
                                        profile.name,
                                        isOn: Binding(
                                            get: { AppSettings.isCaptureProfileActive(profile) },
                                            set: { _ in onApplyProfile(profile) }
                                        )
                                    )
                                }
                            }
                        }

                        Divider()

                        Button(String(localized: "Manage Profiles…", bundle: .localization)) {
                            onManageProfiles()
                        }
                    } label: {
                        Label(String(localized: "Profiles", bundle: .localization), systemImage: "rectangle.stack.badge.play")
                    }
                    .help(String(localized: "Apply a saved capture profile or manage profiles", bundle: .localization))
                }
            }
    }
}

private struct ProfileDetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .frame(width: 70, alignment: .leading)
                .foregroundStyle(AppTheme.textSecondary)
            Text(value)
            Spacer()
        }
        .font(.system(size: 12, weight: .medium, design: .rounded))
    }
}

private extension CaptureProfile {
    var videoDetail: String {
        "\(videoCodecRawValue.uppercased()) · \(captureResolutionRawValue) · \(frameRate) fps · \(Int(bitrateMbps)) Mbps"
    }

    var captureDetail: String {
        if captureModeRawValue == CaptureMode.dualSideBySide.rawValue {
            return String(localized: "Dual display · \(dualCaptureSaveModeRawValue)", bundle: .localization)
        }
        return String(localized: "Single display", bundle: .localization)
    }

    var audioDetail: String {
        let system: String
        if !captureSystemAudio {
            system = String(localized: "Off", bundle: .localization)
        } else if perAppAudioEnabled {
            system = String(localized: "Selected app", bundle: .localization)
        } else if let muted = mutedAudioAppBundleIDs, !muted.isEmpty {
            system = String(localized: "All apps (\(muted.count) muted)", bundle: .localization)
        } else {
            system = String(localized: "All apps", bundle: .localization)
        }
        let mic = captureMicrophone
            ? String(localized: "Mic on", bundle: .localization)
            : String(localized: "Mic off", bundle: .localization)
        let merge = (mergeAudioTracks ?? true)
            ? String(localized: "Merged", bundle: .localization)
            : String(localized: "Separate tracks", bundle: .localization)
        return "\(system) · \(mic) · \(merge)"
    }

    var bufferDetail: String {
        let longBuffer = longBufferEnabled
            ? String(localized: "\(longBufferDurationMinutes)m long buffer", bundle: .localization)
            : String(localized: "Long buffer off", bundle: .localization)
        return String(localized: "\(Int(memoryCapMB)) MB cap · queue \(queueDepth) · \(longBuffer)", bundle: .localization)
    }

    var cameraDetail: String {
        guard let cameraOverlayEnabled else { return String(localized: "Not included", bundle: .localization) }
        if !cameraOverlayEnabled { return String(localized: "Camera off", bundle: .localization) }
        var parts = [String(localized: "Camera on", bundle: .localization)]
        if let cameraPosition { parts.append(cameraPosition) }
        if let cameraSize { parts.append(cameraSize) }
        if let cameraResolution { parts.append(cameraResolution) }
        if let cameraBorderEnabled, !cameraBorderEnabled { parts.append(String(localized: "no border", bundle: .localization)) }
        if let cameraDeviceID, !cameraDeviceID.isEmpty { parts.append(String(localized: "specific camera", bundle: .localization)) }
        return parts.joined(separator: " · ")
    }
}
