# Corvus Hub

Corvus Hub is a native macOS 14+ app for Apple Silicon. It manages local tools through declarative modules and shows agent progress and system health in a menu bar app and the Battleship HUD.

## Build and open

Install Apple's Xcode Command Line Tools, then run:

```sh
./scripts/build-app.sh
open 'dist/Corvus Hub.app'
```

The build produces a locally ad-hoc-signed app. Use `debug` as the build script argument for a development build. The app creates missing Hub config and built-in manifests on first launch. It installs optional tools only on request.

## Use

- **HUD** shows the CPU, RAM and home-volume disk history, free disk space, network interface, Nightfall SSH reachability, agent status and module health. **Control–Option–Command–H** expands or collapses the overlay. Use the menu bar icon to show or hide it.
- **Modules** discovers manifests, generates settings controls and runs install, foreground start, stop, restart and status commands. The log shows stdout/stderr and the health dot shows a crash.
- **Add module** installs a Homebrew formula/cask or clones a GitHub repository. Edit the resulting manifest before starting a new module. Fork uses the current authenticated GitHub CLI account and keeps a copy of the previous checkout.
- **Keys** edits Karabiner profiles, simple key remaps and complex rules as JSON. Apply saves a backup and selects the active profile through [karabiner_cli](https://karabiner-elements.pqrs.org/docs/manual/misc/command-line-interface/).
- **Windows** edits AeroSpace TOML, offers a root-layout picker, and refreshes the workspace and window list. Apply calls [AeroSpace reload-config](https://nikitabobko.github.io/AeroSpace/commands.html#reload-config) with diagnostics in Hub. Backups are stored alongside the tool's config.
- **Whitney** runs an existing `stayawake` from PATH, including user-local installs. The opt-in daily schedule uses local whole hours, supports overnight windows and runs while Hub is open. Manual control lasts until the next schedule transition.
- **Harrie** is an opt-in hotspot watchdog. Join and save the iPhone hotspot once in macOS, enter its exact name in Harrie, save it, and select **Start watching**. While Hub is open, Harrie attempts to rejoin the saved hotspot once macOS has reported no network route for 20 seconds. Retries are spaced at least 30 seconds apart. A working connection is left in place. The HUD shows the watchdog state and tracks Nightfall SSH separately. Harrie does not store a password, change VPN settings, or send notifications.
- **Presence** saves the desired enabled state. macOS Now Playing integration and Discord IPC are placeholders.
- **Settings** edits `~/.corvus/hub.toml`. Set `[theme]` keys `font`, `green` and `amber`, and `[hud]` keys `position` (`top`, `bottom`, `side`), `hotkey`, `click_through` and `nightfall_host`. The expanded overlay accepts clicks.

Notifications are disabled throughout v0.1, including when `~/.corvus/notify.off` exists. Commands receive `NOTIFY=off`. Hub does not call ntfy or AppleScript. Third-party commands are trusted local code and must honor the notification contract themselves.

Set `CORVUS_HUB_HOME` to an absolute directory to isolate Hub manifests, theme and agent reports for development. Keys and Windows still refer to the current user's tool configs, so use their read-only views when testing with this override.

## Scope

Agent credits, tasks and ETAs come from reporters. Hub does not fetch quotas from agent providers. Metered network status is an OS hint, not a confirmed hotspot. Nightfall uses SSH with host-key verification. GitHub forks, installs, and Karabiner/AeroSpace writes require explicit button actions and the corresponding local permissions. AeroSpace has no dedicated animation switch in Hub. Start processes are supervised only while Hub runs. Logs are bounded and session-local.

Read [STATUS.md](STATUS.md) to report agent status and [MODULES.md](MODULES.md) to write a module. The Hub source is [MIT licensed](LICENSE). Third-party tools remain separately distributed under their own licenses.
