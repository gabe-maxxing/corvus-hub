# Corvus Hub menu bar setup

Open **Corvus Control → Settings**. Drag items with Command held or move them with the arrows in Hub's **Menu Bar** page. Hub applies your saved order to newly registered items. macOS controls placement relative to other apps, the notch and system controls.

## Clean up Apple's items

1. Open **System Settings → Menu Bar** on newer macOS. On earlier versions use **Control Center** in System Settings.
2. Hide Wi-Fi, Battery and Spotlight where macOS offers a visibility setting. Remove extra pinned Control Center controls through **Edit Controls**. If a visibility option is unavailable on your macOS version, leave that system item in place.
3. Open **Clock Options → Style → Analog**. The system clock stays available beside Corvus's date item.
4. Use other apps' menu-bar settings to hide their items or arrange a collapsible section with the Corvus divider.

Apple documents the available visibility settings and clock styles. [Menu Bar settings](https://support.apple.com/en-asia/guide/mac-help/mchlad96d366/mac) · [Clock options](https://support.apple.com/en-mt/guide/mac-help/mchlb3236e90/mac)

## Hide Others

Enable the optional Corvus divider in **Menu Bar** settings. With Command held, move third-party items into the section to its left. Click the chevron to collapse or restore that section. Layout depends on macOS, available menu bar space, and how other items are arranged. Leave it off if it conflicts with another menu manager.

The divider uses Corvus's own AppKit implementation. Ice uses GPL-3.0 and remains a separate option if you want automatic third-party item management. [Ice license](https://github.com/jordanbaird/Ice/blob/main/LICENSE)

## Configure Hub

```toml
[menu_bar]
order = ["webcam", "battery", "system", "harrie", "clock", "control", "agents"]
hidden = []
clock_format = "EEE d MMM HH:mm"
stuck_minutes = 5
pixel_icons = true
credits_inline = false
hide_others_section = false
# webcam_symbol = "video"
```

Per-item symbol overrides use `<item>_symbol`. The expanded Battleship panel is available with **Control–Option–Command–H** or by opening `corvus-hub://battleship` from Raycast.

Camera activity uses CoreMediaIO. macOS shows the owning app in its Control Center privacy indicator. Wi-Fi SSID and signal availability depend on system access. A detected IPv4 tunnel indicates presence of a tunnel interface. Nightfall SSH is reported separately. Brightness and Focus open their native controls. Presence saves a preference, and the lock-in mode is a saved Hub mode label.

Agents with Hub-owned CLI processes can pause, resume or stop. Reports from external agents can be inspected and replayed into the orchestrator draft. Credit values come from the provider configuration or the latest agent report. See the status protocol for optional reporting fields. [STATUS.md](STATUS.md)
