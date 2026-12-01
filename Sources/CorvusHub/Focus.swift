import AppKit
import SwiftUI

enum CorvusFocus: String, CaseIterable, Identifiable {
    case open = "Open", focus = "Focus", deep = "Deep work"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .open: "sun.horizon"
        case .focus: "scope"
        case .deep: "moon.stars"
        }
    }

    var caption: String {
        switch self {
        case .open: "Free roam"
        case .focus: "Lock in"
        case .deep: "Nightfall"
        }
    }

    static func current(_ value: String) -> Self { Self(rawValue: value) ?? .open }

    @MainActor static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct FocusView: View {
    @ObservedObject var bar: MenuBarController
    @ObservedObject var hub: Hub
    private var mode: CorvusFocus { .current(bar.preferences.mode) }

    var body: some View {
        Page("Corvus Focus") {
            HStack(spacing: 14) {
                Image(systemName: mode.symbol).font(.system(size: 38))
                VStack(alignment: .leading, spacing: 5) {
                    Text("LOCK-IN MODE").font(.caption.monospaced().bold()).tracking(2)
                    Text(mode.rawValue).font(.largeTitle.monospaced().bold())
                }
                Spacer()
            }
            .foregroundStyle(StudioAppearance(hub.themeText).tint)
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hubHex: StudioAppearance(hub.themeText).background, fallback: .black),
                        in: RoundedRectangle(cornerRadius: 12))

            ForEach(CorvusFocus.allCases) { choice in
                Button {
                    bar.set("lock_in_mode", choice.rawValue)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: choice.symbol).frame(width: 24)
                        VStack(alignment: .leading) {
                            Text(choice.rawValue).font(.headline)
                            Text(choice.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if choice == mode { Label("Active", systemImage: "checkmark.circle.fill") }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .buttonStyle(.bordered)
                .accessibilityAddTraits(choice == mode ? .isSelected : [])
            }
            if !bar.message.isEmpty { Text(bar.message).foregroundStyle(.secondary).textSelection(.enabled) }
            Divider()
            Button("Manage macOS Focus…") { CorvusFocus.openSystemSettings() }
            Text("Corvus modes are saved in Hub. macOS Focus controls system notifications.")
                .foregroundStyle(.secondary)
        }
    }
}

struct HarrieBrand: View {
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 10 : 18) {
            if let sprite = SpriteFiles.image("court:harrie") {
                Image(nsImage: sprite)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(width: compact ? 32 : 70, height: compact ? 28 : 64)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("HARRIE 0")
                    .font(.system(size: compact ? 15 : 30, weight: .black, design: .monospaced))
                Text(compact ? "WI-FI WATCHDOG" : "CRIMINEEL GOED IN WI-FI")
                    .font(.caption.monospaced().bold())
                    .tracking(compact ? 1 : 2)
                if !compact { Text("Wi-Fi · iPhone hotspot · Tailscale").font(.subheadline.monospaced()) }
            }
            Spacer()
            Image(systemName: "wifi").font(.system(size: compact ? 18 : 30))
                .accessibilityHidden(true)
        }
        .foregroundStyle(Color(hubHex: "#FFBD58", fallback: .orange))
        .padding(compact ? 10 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hubHex: "#1C1611", fallback: .black), in: RoundedRectangle(cornerRadius: 10))
    }
}
