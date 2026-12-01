# Corvus Hub on Linux

This is how I’d build it today. Start with one Rust process for the Hub and put desktop integration behind adapters. Corvus Nightfall (Ubuntu) is the concrete Linux acceptance target. Corvus OS should later read the same config and use the same storage and wire contracts.

## Shared state and transport

Keep `~/.corvus/hub.toml`, `~/.corvus/brain.db`, the [bus envelope and control messages](../BUS.md), and the [crow-v0 codec](../CROW.md). Use fixtures with SQLite copies from both platforms and preserve unknown TOML keys. Keep state local and exchange updates via the bus or explicit snapshots. Never mount or synchronize a live SQLite file across hosts. Back up the DB before migrations and use SQLite online backup for snapshots. Keep the optional Nightfall listener disabled by default and honor `~/.corvus/notify.off`. The user-facing health surfaces and debug traces stay in the Hub.

## Modules

| Module | First implementation | Acceptance |
| --- | --- | --- |
| Shared brain and bus | Rust config, SQLite migration and storage adapters, Unix socket and loopback HTTP, crow-v0 fixtures | Open a copied macOS fixture; match ACK/NACK, timeout and codec behavior against macOS fixtures |
| Window management | Fork niri if needed; start with its IPC and event stream. Preserve the active column and scroll position when a new window opens | Show live workspaces and run a scripted open-window placement test with no disruptive viewport shift |
| Keys | Explore keyd and kanata; implement a thin adapter around whichever handles the required remaps and reload workflow first | Validate and dry-run a remap; apply via a separately installed backend with explicit permissions |
| Wayland bar | Own Rust layer-shell surface. Render webcam, battery, CPU/RAM/DISK, Harrie Wi-Fi, day/date, control view, and agents | Demo all seven items with fixture data, then test on niri with output scale and keyboard accessibility |
| Camera and battery | Camera usage from available PipeWire/session data, battery from UPower or sysfs | Show usage/charging status or an explicit unavailable state |
| Stats | Read /proc and sysfs; use lm-sensors for optional readings | Verify CPU/RAM/mount free space against system tools; degrade gracefully if sensors are absent |
| Harrie | NetworkManager D-Bus adapter for hotspot and VPN status; reconnect using saved connection profiles | Reconnect to an explicitly selected test hotspot while leaving an active working connection in place |
| Reminders and notes | CalDAV tasks and Markdown folders scoped to user selections | Two-way task completion on a test calendar; round-trip Markdown without touching unselected files |
| Voice | whisper.cpp with CPU fallback and opt-in CUDA or Vulkan | Transcribe a checked-in public-domain audio fixture and document capability detection |
| Launcher | Own simple launcher protocol or expose a Walker/Ulauncher extension | Open a folder, bundle, or graph node by stable ID from a launcher shortcut |
| Nightfall integration | Run Ubuntu fixture tests, then smoke-test native Wayland and hardware adapters on Nightfall | Publish reproducible matrix for Ubuntu, architecture, compositor, backend versions and unavailable capabilities |

Start with shared fixture coverage, the IPC read-only workspace view and fixture-driven bar. Add hardware access, credentials and input-system writes behind explicit opt-in controls. Test protocols with disposable data directories, and label unavailable integrations in the UI when a backend is missing.
