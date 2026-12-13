import AppKit
import SwiftUI

extension LampRGB {
    var screenColor: NSColor {
        guard !isOff else { return .secondaryLabelColor }
        // rgbread reports LED values after gamma correction. Convert them back
        // for display so mixed colors such as orange stay recognizable on screen.
        func channel(_ value: Int) -> CGFloat { CGFloat(pow(Double(value) / 255, 1 / 2.2)) }
        return NSColor(srgbRed: channel(red), green: channel(green), blue: channel(blue), alpha: 1)
    }
}

extension LampControl {
    var lampColor: NSColor { rgb?.screenColor ?? .secondaryLabelColor }
}

struct LampPanel: View {
    @ObservedObject var control: LampControl
    @ObservedObject var toastSettings: ToastSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: control.symbolName)
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(Color(nsColor: control.lampColor))
                    .frame(width: 46, height: 46)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    Text("נורת הסוכן").font(.system(size: 18, weight: .semibold))
                    Text(control.paused ? "עדכונים מושהים" : (control.virtualMode ? "מצב וירטואלי · ללא נורה" : "מחובר לנורת USB"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if control.busy {
                    ProgressView().controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Circle().fill(Color(nsColor: control.lampColor)).frame(width: 8, height: 8)
                Text(control.colorDescription)
                    .font(.system(size: 13, weight: .medium))
            }

            HStack(spacing: 10) {
                Button {
                    Task { await control.setEnabled(true) }
                } label: {
                    Label("הדלקה", systemImage: "power").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.accentColor)
                .accessibilityIdentifier("lamp-on")

                Button {
                    Task { await control.setEnabled(false) }
                } label: {
                    Label("כיבוי", systemImage: "moon.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("lamp-off")
            }
            .controlSize(.large)
            .disabled(control.busy)

            VStack(alignment: .leading, spacing: 5) {
                Toggle("הודעות סטטוס", isOn: $toastSettings.enabled)
                    .toggleStyle(.switch).controlSize(.small)
                    .accessibilityIdentifier("status-toasts")
                Text("אפשר לכבות הודעות ולהשאיר את הנורה פעילה.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }

            if let error = control.error {
                Text(error).font(.system(size: 11)).foregroundStyle(.red).lineLimit(4)
            } else {
                Text("כיבוי נשמר עד להדלקה ידנית.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }

            Divider()
            HStack {
                Text("השליטה זמינה מסרגל התפריטים")
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                Button("סגירה") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                    .help("סוגר את הבקרה בלבד; מצב הנורה נשמר")
            }
        }
        .padding(20)
        .frame(width: 320)
        .environment(\.layoutDirection, .rightToLeft)
    }
}
