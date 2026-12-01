# Corvus Agents in Hub

The [Corvus Agents fork](https://github.com/gabe-maxxing/corvus-agents) tracks T3 Code. See the [architecture notes](https://github.com/gabe-maxxing/corvus-agents/blob/main/ARCHITECTURE.md) for how provider instances, the server and its clients fit together.

## Start the server

Install a T3 CLI with the `thread start` and `thread show` commands on the Hub's PATH. The adapter was tested with the upstream v0.1.13 Apple Silicon CLI. You can also use a CLI built from the fork. Place the launcher in `~/.local/bin` if Hub is launched from Finder. Start **Corvus Agents** in **Modules**. This creates a separate T3 environment under `~/.corvus/modules/corvus-agents/state` on port 41278.

Use **Accounts → Pair browser** for initial browser access. Add the project in T3 or use:

```sh
t3 project add /absolute/path/to/workspace --base-dir ~/.corvus/modules/corvus-agents/state
```

Choose the project's permission mode in T3. Start in a throwaway workspace with a restrictive mode before granting a provider access to a real project.

## Set up seats

Create provider instances in **T3 → Settings → Providers**. Use one instance ID per seat and an explicit separate profile directory for each additional account. Use the same profile directory in Hub's `profile` field. Omit it for the provider's default profile. Choose a model slug advertised by that instance. Find named instance IDs in T3's local provider settings for this environment.

Put the routing metadata in `~/.corvus/hub.toml`:

```toml
[agent_layer]
enabled = true
project = "/absolute/path/to/workspace"
hub = "claude-primary"
claude = "claude-primary"
codex = "codex-work"

[agent_seats.claude-primary]
name = "Claude primary"
driver = "claude"
instance = "claudeAgent"
model = "claude-haiku-4-5"

[agent_seats.codex-work]
name = "Codex work"
subscription = "Work subscription"
driver = "codex"
instance = "YOUR_T3_INSTANCE_ID"
model = "YOUR_T3_MODEL_SLUG"
profile = "~/.codex_work"

[credits]
codex-work_daily_tokens = 20000
```

Use **Accounts → Log in** to open the official Codex or Claude CLI login for the selected profile. For other drivers the button opens the T3 browser pairing flow so you can use the provider's supported login. The Hub status check reads the Codex or Claude CLI's reported sign-in status. Subscription labels are supplied by you and credits are estimates from Hub-observed prompts and replies. The T3 route uses provider-managed sign-in. Hub stores routing metadata and does not provide API-key entry in this flow.

## Observe and approve

Hub sends prompts on stdin to T3's authenticated local CLI, follows each launched thread, and writes its state and reply into the Hub graph. Delegation keeps its Corvus bus envelopes and crow experiment records. Open a T3 thread from the graph or use **Replay in T3** in the Agents menu. Use T3 to steer, pause or stop a thread.

For remote approval, select **Accounts → Pair phone via Tailscale** and scan the short-lived QR code in the T3 phone client. This explicitly invokes T3's Tailscale HTTPS publishing flow and pairs the phone with orchestration read and operate scopes. The local server binds to loopback by default. Keep Tailscale connected on both devices.

The Hub currently projects threads it launches. It does not import unrelated T3 threads or every streaming timeline event. Seat ETA and provider-reported quota are not yet imported. Hub folders and bundles are not yet mirrored in T3 clients.
