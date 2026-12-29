import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins
import Branding
import Defaults
import CompanionServer
import Localization
import os

private let companionLogger = Logger(subsystem: "com.replaycap", category: "CompanionServer")

public struct CompanionSettingsView: View {
    @Default(.companionServerEnabled) private var companionServerEnabled
    @Default(.companionServerPort) private var companionServerPort
    @Default(.companionHideSensitiveInfo) private var hideSensitiveInfo
    @Default(.companionCustomServerName) private var customServerName
    @ObservedObject private var server = CompanionServer.shared
    @ObservedObject private var pairingManager = CompanionPairingManager.shared

    @State private var portDraft: String = ""
    @State private var isPortInvalid: Bool = false
    @FocusState private var isPortFocused: Bool
    @State private var serverNameDraft: String = ""
    @State private var isEditingServerName: Bool = false
    @State private var showRevokeAllAlert = false
    @State private var showQRCode = false
    @State private var deviceToRevoke: PairedDevice? = nil
    @State private var deviceToRename: PairedDevice? = nil
    @State private var renameDraft: String = ""
    @State private var clickMonitor: Any? = nil

    public init() {}

    public var body: some View {
        Form {
            serverStatusSection
            networkSection
            qrPairingSection
            pairedDevicesSection
        }
        .formStyle(.grouped)
        .alert(String(localized: "Revoke All Paired Devices?", bundle: .localization), isPresented: $showRevokeAllAlert) {
            Button(String(localized: "Revoke All", bundle: .localization), role: .destructive) {
                pairingManager.revokeAllDevices()
            }
            Button(String(localized: "Cancel", bundle: .localization), role: .cancel) {}
        } message: {
            Text("All paired phones and tablets will be disconnected and will need to request authorization again to reconnect.", bundle: .localization)
        }
        .alert(
            String(localized: "Revoke '\(deviceToRevoke?.name ?? String(localized: "Device", bundle: .localization))'?", bundle: .localization),
            isPresented: Binding(
                get: { deviceToRevoke != nil },
                set: { if !$0 { deviceToRevoke = nil } }
            ),
            presenting: deviceToRevoke
        ) { device in
            Button(String(localized: "Revoke", bundle: .localization), role: .destructive) {
                pairingManager.revokeDevice(id: device.id)
            }
            Button(String(localized: "Cancel", bundle: .localization), role: .cancel) {}
        } message: { _ in
            Text("This device will be disconnected and will need to request authorization again to reconnect to your Mac.", bundle: .localization)
        }
        .alert(
            String(localized: "Rename '\(deviceToRename?.name ?? String(localized: "Device", bundle: .localization))'", bundle: .localization),
            isPresented: Binding(
                get: { deviceToRename != nil },
                set: { if !$0 { deviceToRename = nil } }
            ),
            presenting: deviceToRename
        ) { device in
            TextField(String(localized: "Device Name", bundle: .localization), text: $renameDraft)
            Button(String(localized: "Save", bundle: .localization)) {
                let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    pairingManager.renameDevice(id: device.id, newName: trimmed)
                }
                deviceToRename = nil
            }
            Button(String(localized: "Cancel", bundle: .localization), role: .cancel) {
                deviceToRename = nil
            }
        } message: { _ in
            Text("Enter a new display name for this device.", bundle: .localization)
        }
        .onAppear {
            portDraft = String(companionServerPort)
            server.refreshLocalIPAddresses()
        }
        .onDisappear {
            removeClickMonitor()
        }
        .onChange(of: companionServerPort) { _, newPort in
            if !isPortFocused {
                portDraft = String(newPort)
            }
        }
        .onChange(of: companionServerEnabled) { _, enabled in
            if enabled {
                do {
                    try server.start(port: UInt16(companionServerPort))
                } catch {
                    companionLogger.error("Failed to start companion server: \(String(describing: error), privacy: .public)")
                }
            } else {
                server.stop()
            }
        }
    }

    // MARK: - Server Status Hero Card

    private var serverStatusSection: some View {
        Section {
            HStack(alignment: .center, spacing: 14) {
                ServerStatusDot(isRunning: server.isRunning)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(server.isRunning
                            ? String(localized: "Companion Server Active", bundle: .localization)
                            : String(localized: "Companion Server Stopped", bundle: .localization))
                            .font(.system(size: 15, weight: .semibold, design: .rounded))

                        if server.isRunning {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(AppTheme.success)
                                    .frame(width: 6, height: 6)
                                Text(server.connectedClientsCount == 1
                                    ? String(localized: "1 connected", bundle: .localization)
                                    : String(localized: "\(server.connectedClientsCount) connected", bundle: .localization))
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundStyle(AppTheme.success)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppTheme.success.opacity(0.12), in: Capsule())
                        }
                    }

                    if companionServerEnabled, !server.isRunning, let error = server.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(server.isRunning
                            ? String(localized: "Listening for connections on port \(String(companionServerPort))", bundle: .localization)
                            : String(localized: "Turn on to control \(AppBranding.name) from the ReplayCap Companion app on your phone or tablet", bundle: .localization))
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                Spacer(minLength: 12)

                Toggle("", isOn: $companionServerEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Server Status", bundle: .localization)
        }
    }

    // MARK: - Connection & Network Section

    private var networkSection: some View {
        Section {
            LabeledContent(String(localized: "Server Name", bundle: .localization)) {
                HStack(spacing: 8) {
                    if isEditingServerName {
                        TextField("", text: $serverNameDraft, prompt: Text(defaultServerName))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 180)
                            .font(.system(.body, design: .rounded))
                            .onSubmit {
                                commitServerNameDraft()
                            }
                            .onExitCommand {
                                cancelServerNameDraft()
                            }

                        Button(String(localized: "Save", bundle: .localization)) {
                            commitServerNameDraft()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button(String(localized: "Cancel", bundle: .localization)) {
                            cancelServerNameDraft()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Text(currentServerName)
                            .font(.system(.body, design: .rounded))
                            .foregroundStyle(AppTheme.textPrimary)

                        if !customServerName.isEmpty {
                            Button(String(localized: "Reset", bundle: .localization)) {
                                resetServerName()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(String(localized: "Reset to Mac's default network name", bundle: .localization))
                        }

                        Button(String(localized: "Edit", bundle: .localization)) {
                            startEditingServerName()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            if server.localIPAddresses.isEmpty {
                LabeledContent(String(localized: "Local IP Address", bundle: .localization)) {
                    HStack(spacing: 8) {
                        Text(hideSensitiveInfo ? "•••.•••.•••.•••" : "127.0.0.1")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(hideSensitiveInfo ? AppTheme.textSecondary : AppTheme.textPrimary)
                        CopyButton(text: "127.0.0.1", tooltip: String(localized: "Copy IP address", bundle: .localization))
                    }
                }
            } else {
                ForEach(Array(server.localIPAddresses.enumerated()), id: \.element) { index, ip in
                    LabeledContent(index == 0
                        ? String(localized: "Local IP Address", bundle: .localization)
                        : String(localized: "Additional IP", bundle: .localization)) {
                        HStack(spacing: 8) {
                            Text(hideSensitiveInfo ? "•••.•••.•••.•••" : ip)
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(hideSensitiveInfo ? AppTheme.textSecondary : AppTheme.textPrimary)
                            CopyButton(text: ip, tooltip: String(localized: "Copy IP address", bundle: .localization))
                        }
                    }
                }
            }

            LabeledContent(String(localized: "Port", bundle: .localization)) {
                HStack(spacing: 8) {
                    TextField("", text: $portDraft, prompt: Text(String(CompanionServer.defaultPort)))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 76)
                        .font(.system(.body, design: .monospaced))
                        .focused($isPortFocused)
                        .onSubmit {
                            commitPortDraft()
                            isPortFocused = false
                            NSApp.keyWindow?.makeFirstResponder(nil)
                        }
                        .onExitCommand {
                            portDraft = String(companionServerPort)
                            isPortInvalid = false
                            isPortFocused = false
                            NSApp.keyWindow?.makeFirstResponder(nil)
                        }
                        .onChange(of: isPortFocused) { _, focused in
                            if focused {
                                setupClickMonitor()
                            } else {
                                removeClickMonitor()
                                commitPortDraft()
                            }
                        }
                        .onChange(of: portDraft) { _, newValue in
                            let filtered = newValue.filter { $0.isNumber }
                            if filtered != newValue {
                                portDraft = filtered
                            }
                            validatePortDraft()
                        }

                    if isPortInvalid {
                        Text("1024–65535")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.danger)
                    }

                    if companionServerPort != Int(CompanionServer.defaultPort) {
                        Button(String(localized: "Reset (\(String(CompanionServer.defaultPort)))", bundle: .localization)) {
                            companionServerPort = Int(CompanionServer.defaultPort)
                            portDraft = String(CompanionServer.defaultPort)
                            isPortInvalid = false
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }

                    CopyButton(text: String(companionServerPort), tooltip: String(localized: "Copy port", bundle: .localization))
                }
            }

            LabeledContent(String(localized: "Bonjour Service", bundle: .localization)) {
                HStack(spacing: 8) {
                    Text(CompanionServer.bonjourServiceType)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(AppTheme.textSecondary)
                    CopyButton(text: CompanionServer.bonjourServiceType, tooltip: String(localized: "Copy Bonjour service name", bundle: .localization))
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Label(String(localized: "Android over USB", bundle: .localization), systemImage: "cable.connector")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)

                Text("To connect an Android device by USB cable without Wi-Fi, run this command in Terminal (requires Android platform tools):", bundle: .localization)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)

                HStack(spacing: 8) {
                    let mediaPort = server.isRunning && server.mediaPort > 0
                        ? Int(server.mediaPort)
                        : min(companionServerPort + 1, 65535)
                    let adbCmd = "adb reverse tcp:\(companionServerPort) tcp:\(companionServerPort) && adb reverse tcp:\(mediaPort) tcp:\(mediaPort)"
                    Text(adbCmd)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.8), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.secondary.opacity(0.2), lineWidth: 0.5))

                    CopyButton(text: adbCmd, label: String(localized: "Copy Command", bundle: .localization), tooltip: String(localized: "Copy adb reverse command", bundle: .localization))
                }

                let mediaPortNote = server.isRunning && server.mediaPort > 0
                    ? Int(server.mediaPort)
                    : min(companionServerPort + 1, 65535)
                Text("Forwards control (port \(String(companionServerPort))) and clip video playback (port \(String(mediaPortNote))). Then tap USB Cable in the ReplayCap Companion app. iPhone and iPad connect over Wi-Fi.", bundle: .localization)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        } header: {
            HStack {
                Text("Connection & Network", bundle: .localization)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        hideSensitiveInfo.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: hideSensitiveInfo ? "eye.slash.fill" : "eye")
                        Text(hideSensitiveInfo
                            ? String(localized: "Hidden", bundle: .localization)
                            : String(localized: "Hide IP", bundle: .localization))
                    }
                    .font(.caption)
                    .foregroundStyle(hideSensitiveInfo ? AppTheme.accent : AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .help(hideSensitiveInfo
                    ? String(localized: "Reveal IP addresses", bundle: .localization)
                    : String(localized: "Hide IP addresses from view", bundle: .localization))
            }
        } footer: {
            Text("Phones and tablets running the ReplayCap Companion app connect over your local network. New devices must be approved on this Mac, and the code on the prompt must match the one on the device.", bundle: .localization)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    // MARK: - QR Code Pairing Section

    private var qrPairingSection: some View {
        Section {
            Toggle(isOn: $showQRCode.animation(.easeInOut(duration: 0.2))) {
                Label(String(localized: "Pair with QR Code", bundle: .localization), systemImage: "qrcode")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }

            if showQRCode {
                let effectivePort = server.isRunning && server.listeningPort > 0
                    ? server.listeningPort
                    : UInt16(clamping: companionServerPort)
                let hosts = server.localIPAddresses.isEmpty ? ["127.0.0.1"] : server.localIPAddresses
                let pairingURI = CompanionPairingURI.make(
                    hosts: hosts,
                    port: effectivePort,
                    serverId: server.serverId,
                    serverName: currentServerName
                )

                VStack(spacing: 10) {
                    ZStack {
                        if let qrImage = Self.qrCodeImage(for: pairingURI) {
                            Image(nsImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 164, height: 164)
                                .padding(10)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .blur(radius: hideSensitiveInfo ? 12 : 0)
                        }

                        if hideSensitiveInfo {
                            VStack(spacing: 6) {
                                Image(systemName: "eye.slash.fill")
                                    .font(.system(size: 20))
                                Text("Hidden while IP is hidden", bundle: .localization)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    Text("Scan in the ReplayCap Companion app to connect using your Mac’s local address and port.", bundle: .localization)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
        } header: {
            Text("Quick Pairing", bundle: .localization)
        }
    }

    private static let qrContext = CIContext()

    private static func qrCodeImage(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = qrContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }

    // MARK: - Paired Devices Section

    private var pairedDevicesSection: some View {
        Section {
            if pairingManager.pairedDevices.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "iphone.slash")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary.opacity(0.7))
                    Text("No Paired Devices", bundle: .localization)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                    Text("Open the ReplayCap Companion app on your phone or tablet on the same network. This Mac will ask you to approve each new device.", bundle: .localization)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                ForEach(pairingManager.pairedDevices) { device in
                    let isConnected = server.isDeviceConnected(id: device.id)
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(AppTheme.accent.opacity(0.12))
                                .frame(width: 34, height: 34)

                            Image(systemName: deviceSymbol(for: device.name))
                                .font(.system(size: 15))
                                .foregroundStyle(AppTheme.accent)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(device.name)
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))

                                if isConnected {
                                    HStack(spacing: 3) {
                                        Circle()
                                            .fill(AppTheme.success)
                                            .frame(width: 5, height: 5)
                                        Text("Active", bundle: .localization)
                                            .font(.system(size: 10, weight: .medium, design: .rounded))
                                            .foregroundStyle(AppTheme.success)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(AppTheme.success.opacity(0.12), in: Capsule())
                                }
                            }

                            Text("Paired \(device.pairedAt.formatted(date: .abbreviated, time: .shortened))", bundle: .localization)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }

                        Spacer(minLength: 8)

                        HStack(spacing: 6) {
                            Button(String(localized: "Rename", bundle: .localization)) {
                                deviceToRename = device
                                renameDraft = device.name
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button(String(localized: "Revoke", bundle: .localization)) {
                                deviceToRevoke = device
                            }
                            .buttonStyle(.bordered)
                            .tint(AppTheme.danger)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                }

                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        showRevokeAllAlert = true
                    } label: {
                        Label(String(localized: "Revoke All Devices…", bundle: .localization), systemImage: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.danger)
                }
                .padding(.top, 4)
            }
        } header: {
            HStack {
                Text("Paired Devices", bundle: .localization)
                Spacer()
                if !pairingManager.pairedDevices.isEmpty {
                    Text("\(pairingManager.pairedDevices.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                }
            }
        }
    }

    // MARK: - Validation & Helpers

    private func validatePortDraft() {
        if let val = Int(portDraft), (1024...65535).contains(val) {
            isPortInvalid = false
        } else {
            isPortInvalid = true
        }
    }

    private func commitPortDraft() {
        if let val = Int(portDraft), (1024...65535).contains(val) {
            isPortInvalid = false
            if val != companionServerPort {
                companionServerPort = val
            }
        } else {
            isPortInvalid = true
            portDraft = String(companionServerPort)
        }
    }

    private var defaultServerName: String {
        Host.current().localizedName ?? AppBranding.name
    }

    private var currentServerName: String {
        let trimmed = customServerName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultServerName : trimmed
    }

    private func startEditingServerName() {
        serverNameDraft = customServerName.isEmpty ? defaultServerName : customServerName
        isEditingServerName = true
    }

    private func commitServerNameDraft() {
        let trimmed = serverNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == defaultServerName {
            customServerName = ""
            server.updateServerName("")
        } else {
            customServerName = trimmed
            server.updateServerName(trimmed)
        }
        isEditingServerName = false
    }

    private func cancelServerNameDraft() {
        serverNameDraft = ""
        isEditingServerName = false
    }

    private func resetServerName() {
        customServerName = ""
        server.updateServerName("")
        isEditingServerName = false
    }

    private func deviceSymbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("ipad") {
            return "ipad"
        } else if lower.contains("iphone") {
            return "iphone"
        } else if lower.contains("mac") {
            return "macbook"
        } else {
            return "smartphone"
        }
    }

    private func setupClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            if let window = event.window,
               let contentView = window.contentView,
               let hitView = contentView.hitTest(event.locationInWindow) {
                if hitView is NSTextView || hitView is NSTextField || hitView.superview is NSTextField {
                    return event
                }
            }
            Task { @MainActor in
                if self.isPortFocused {
                    self.commitPortDraft()
                    self.isPortFocused = false
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
            }
            return event
        }
    }

    private func removeClickMonitor() {
        if let monitor = clickMonitor {
            NSEvent.removeMonitor(monitor)
            clickMonitor = nil
        }
    }
}

// MARK: - Subviews

private struct ServerStatusDot: View {
    let isRunning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(isRunning ? AppTheme.success : Color.secondary.opacity(0.4))
            .frame(width: 10, height: 10)
            .overlay {
                if isRunning && !reduceMotion {
                    PulseRing()
                }
            }
    }

    private struct PulseRing: View {
        @State private var expanded = false

        var body: some View {
            Circle()
                .stroke(AppTheme.success.opacity(0.45), lineWidth: 1.5)
                .scaleEffect(expanded ? 2.5 : 1)
                .opacity(expanded ? 0 : 1)
                .onAppear {
                    withAnimation(.easeOut(duration: 2.0).repeatForever(autoreverses: false)) {
                        expanded = true
                    }
                }
        }
    }
}

private struct CopyButton: View {
    let text: String
    var label: String? = nil
    var tooltip: String = String(localized: "Copy", bundle: .localization)

    @State private var justCopied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            justCopied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                justCopied = false
            }
        } label: {
            if let label {
                HStack(spacing: 4) {
                    Image(systemName: justCopied ? "checkmark" : "doc.on.doc")
                    Text(justCopied ? String(localized: "Copied", bundle: .localization) : label)
                }
                .font(.caption)
            } else {
                Image(systemName: justCopied ? "checkmark" : "doc.on.doc")
                    .font(.caption)
                    .foregroundStyle(justCopied ? AppTheme.success : AppTheme.textSecondary)
            }
        }
        .buttonStyle(.borderless)
        .help(justCopied ? String(localized: "Copied!", bundle: .localization) : tooltip)
        .accessibilityLabel(justCopied ? String(localized: "Copied", bundle: .localization) : tooltip)
    }
}
