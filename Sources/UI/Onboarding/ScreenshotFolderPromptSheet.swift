import Branding
import Defaults
import Localization
import Save
import SwiftUI

/// One-time prompt shown to existing users after updating to the version that
/// introduces current-screen screenshots. Users can pick a folder right away
/// or decline with "No Thanks"; declining leaves screenshots disabled until
/// they choose a folder later.
struct ScreenshotFolderPromptSheet: View {
    @Default(.screenshotDirectoryPath) private var screenshotDirectoryPath
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(AppTheme.accent)

                Text("Choose a Screenshots Folder", bundle: .localization)
                    .font(.system(size: 20, weight: .bold, design: .rounded))

                Text("\(AppBranding.name) can now take quick PNG screenshots of your current screen with a hotkey. Choose where you'd like screenshots saved — or say no if you don't need screenshots.", bundle: .localization)
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(
                    screenshotDirectoryPath.isEmpty
                        ? String(localized: "No folder selected", bundle: .localization)
                        : String(localized: "Selected folder", bundle: .localization)
                )
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)

                HStack(spacing: 10) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(screenshotDirectoryPath.isEmpty ? AppTheme.textSecondary : AppTheme.accent)
                    Text(
                        screenshotDirectoryPath.isEmpty
                            ? String(localized: "None — screenshots won't be saved until you pick a folder", bundle: .localization)
                            : UserHome.abbreviateForDisplay(screenshotDirectoryPath)
                    )
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(screenshotDirectoryPath.isEmpty ? AppTheme.textSecondary : AppTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    Spacer()
                }
            }
            .padding(12)
            .background(AppTheme.backgroundSecondary)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadiusSmall, style: .continuous))

            Text("You can change this or set a screenshot hotkey anytime in Settings.", bundle: .localization)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)

            HStack {
                Button(String(localized: "No Thanks", bundle: .localization)) {
                    Defaults[.didPromptForScreenshotDirectory] = true
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(String(localized: "Choose Folder…", bundle: .localization)) {
                    if let path = ScreenshotDirectoryAccess.promptUserToChoose() {
                        screenshotDirectoryPath = path
                        Defaults[.didPromptForScreenshotDirectory] = true
                        dismiss()
                    }
                }
                .buttonStyle(AccentButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .background(AppTheme.backgroundPrimary)
        .themedWindowRoot()
        .onDisappear {
            Defaults[.didPromptForScreenshotDirectory] = true
        }
    }
}
