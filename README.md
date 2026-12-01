# Corvus Hub

Corvus Hub is a native macOS 14+ app for Apple Silicon. It manages local tools through declarative modules and shows agent progress and system health in a menu bar app and the Battleship HUD.

Corvus Hub v0.4.2 adds nested folders, Desk bundles, appearance settings and a sprite editor. [Folders and bundles](FOLDERS.md)

The seven native menu-bar items remain available. The full Battleship panel opens on demand. See the menu-bar cleanup and configuration guide. [SETUP.md](SETUP.md)

![Corvus Hub development menu bar](docs/menu-bar.png)

*Menu bar shown from the current development branch.*

## Install on macOS

Corvus Hub requires macOS 14 or newer and Apple Silicon.

```sh
brew install --cask gabe-maxxing/corvus/corvus-hub
```

For manual installation, download the Apple Silicon DMG from [GitHub Releases](https://github.com/gabe-maxxing/corvus-hub/releases), verify it against the release's `SHA256SUMS`, then drag Corvus Hub to Applications.

If Gatekeeper blocks a build published without Apple notarization, try Control-click → **Open** on versions of macOS that offer it. On newer systems, attempt to open it once, then use **System Settings → Privacy & Security → Open Anyway**. For a trusted, verified download, the command-line equivalent is `xattr -d com.apple.quarantine "/Applications/Corvus Hub.app"`.

The original v0.1.0 build updates through Releases or Homebrew (`brew upgrade --cask corvus-hub`). Builds with Sparkle offer **Corvus Hub → Check for Updates** and periodic checks via the signed [appcast](https://gabe-maxxing.github.io/corvus-hub/appcast.xml).

Bundled manifests cover Karabiner-Elements, AeroSpace, Whitney, Harrie and the Presence placeholder. Upstream license details are in [NOTICE.md](NOTICE.md). See the [changelog](CHANGELOG.md) for what each version ships.

## Build and open

Install Apple's Xcode Command Line Tools, then run:

```sh
./scripts/build-app.sh
open 'dist/Corvus Hub.app'
```

The build produces a locally ad-hoc-signed app. Use `debug` as the build script argument for a development build. The app creates missing Hub config and built-in manifests on first launch. It installs optional tools only on request.

## Use

- **HUD** shows the CPU, RAM and home-volume disk history, Nightfall SSH reachability, and module health. Open Battleship with **Control–Option–Command–H** or `corvus-hub://battleship`.
- **Modules** discovers manifests, generates settings controls and runs install, foreground start, stop, restart and status commands. The log shows stdout/stderr and the health dot shows a crash.
- **Add module** installs a Homebrew formula/cask or clones a GitHub repository. Edit the resulting manifest before starting a new module. Fork uses the current authenticated GitHub CLI account and keeps a copy of the previous checkout.
- **Keys** edits Karabiner profiles, simple key remaps and complex rules as JSON. Apply saves a backup and selects the active profile through [karabiner_cli](https://karabiner-elements.pqrs.org/docs/manual/misc/command-line-interface/).
- **Windows** edits AeroSpace TOML, offers a root-layout picker, and refreshes the workspace and window list. Apply calls [AeroSpace reload-config](https://nikitabobko.github.io/AeroSpace/commands.html#reload-config) with diagnostics in Hub. Backups are stored alongside the tool's config.
- **Whitney** runs an existing `stayawake` from PATH, including user-local installs. The opt-in daily schedule uses local whole hours, supports overnight windows and runs while Hub is open. Manual control lasts until the next schedule transition.
- **Harrie** is an opt-in hotspot watchdog. Join and save the iPhone hotspot once in macOS, enter its exact name in Harrie, save it, and select **Start watching**. While Hub is open, Harrie attempts to rejoin the saved hotspot once macOS has reported no network route for 20 seconds. Retries are spaced at least 30 seconds apart. A working connection is left in place. The HUD shows the watchdog state and tracks Nightfall SSH separately. Harrie does not store a password, change VPN settings, or send notifications.
- **Presence** saves the desired enabled state. macOS Now Playing integration and Discord IPC are placeholders.
- **Settings** edits `~/.corvus/hub.toml`. Set `[theme]` keys `font`, `green` and `amber`, and `[hud]` keys `hotkey` and `nightfall_host`. Configure menu items in `[menu_bar]`.

Notifications stay off. Managed commands receive `NOTIFY=off` and third-party modules must honor the existing `~/.corvus/notify.off` contract. Hub uses AppleScript only for the selected Notes integration.

Set `CORVUS_HUB_HOME` to an absolute directory to isolate Hub manifests, theme and agent reports for development. Keys and Windows still refer to the current user's tool configs, so use their read-only views when testing with this override.

## Scope

Agent task and ETA reports come from reporters. Metered network status comes from macOS. Nightfall uses SSH with host-key verification. GitHub forks, installs, and Karabiner/AeroSpace writes require explicit button actions and the corresponding local permissions. AeroSpace has no dedicated animation switch in Hub. Start processes are supervised only while Hub runs. Logs are bounded and session-local.

Read [STATUS.md](STATUS.md) to report agent status and [MODULES.md](MODULES.md) to write a module. The Hub source is [MIT licensed](LICENSE). Third-party tools remain separately distributed under their own licenses.

## Command center

Open your daily apps, inspect background services and processes, manage notification sources, or set up an agent. [Command center guide](COMMAND_CENTER.md).

## Corvus Studio

Customize the Hub, make sprites and terminal art, open VMware guests, or draft an OS branding variant. [Studio guide](STUDIO.md).

## Corvus Agents

The optional T3 route runs the orchestrator and delegates in named provider instances and links their threads in Hub. [Set up the agent layer](AGENT_LAYER.md).

## Brain, orchestrator and integrations

The main window opens on **Orchestrator**. Use **Delegate** to select Codex or Claude Code, enable **Auto-plan** to let the orchestrator choose up to two subtasks, or configure an API agent with the provider's environment variables. Hub keeps its history, graph, bus and experiment rows in `~/.corvus/brain.db`. See [BUS.md](BUS.md), [CROW.md](CROW.md) and [FORGE.md](FORGE.md).

CLI orchestration uses the signed-in Claude Code CLI, with `ANTHROPIC_API_KEY` as fallback. Optional API agents use `XAI_API_KEY` + `CORVUS_GROK_MODEL`, `DEEPSEEK_API_KEY` + `CORVUS_DEEPSEEK_MODEL`, and `OPENROUTER_API_KEY` + `CORVUS_FREE_MODEL`. Provide values in the launching environment, never in the manifests. For organization API usage, configure `ANTHROPIC_ADMIN_KEY` and/or `OPENAI_ADMIN_KEY`, then use **Credits → Refresh provider usage**. Local credits are estimates against your configured budgets and reset at local midnight.

```toml
[credits]
claude_daily_tokens = 200000
codex_daily_tokens = 200000
# anthropic_api_daily_tokens = 2000000
# openai_api_daily_tokens = 2000000
```

Use **Reminders** and **Notes** to find iCloud lists or folders. Choose a source, open **Choose what to import**, search its titles and check individual items before applying. Hub reads or stores note content and reminder details only for the chosen items. Unchecking removes the Hub copy and its graph links. The iCloud original and any Express chats remain available. Items imported by an earlier release appear checked. Use **New note** or **New reminder** to pick an iCloud destination and create an item that also appears in Hub. Notes with rich embedded content are read-only. Express sends the chosen item's text to the orchestrator when you click its action.
