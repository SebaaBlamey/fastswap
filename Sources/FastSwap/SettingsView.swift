import ApplicationServices
import FastSwapCore
import SwiftUI

struct SettingsView: View {
    @AppStorage(Prefs.swipeKey) private var swipeEnabled = true
    @AppStorage(Prefs.keysKey) private var keysEnabled = true
    @ObservedObject private var switcher = SpaceSwitcher.shared

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $swipeEnabled) {
                    Label("Instant three-finger swipe", systemImage: "hand.draw")
                }
                Toggle(isOn: $keysEnabled) {
                    Label("Instant ⌃ + ← / →", systemImage: "keyboard")
                }
            } header: {
                Text("Space switching")
            } footer: {
                Text("Acts on the display under the cursor. Does nothing at the first or last Space.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Permissions") {
                HStack(spacing: 8) {
                    Image(systemName: switcher.isTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(switcher.isTrusted ? .green : .orange)
                    Text(switcher.isTrusted ? "Accessibility granted" : "Accessibility access missing")
                    Spacer()
                    Button(switcher.isTrusted ? "Review" : "Grant") { openAccessibilitySettings() }
                }
                Text("The swipe starts working as soon as the permission is granted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 340)
        .onChange(of: keysEnabled) { _, _ in
            SpaceSwitcher.shared.applySystemShortcuts()
        }
    }
}
