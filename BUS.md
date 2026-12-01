# Corvus bus

Corvus Hub persists every accepted envelope in `~/.corvus/brain.db` and creates a graph message node. The same HTTP protocol is available over IPv4 loopback on port 7777 and the owner-only directory `~/.corvus/bus/hub.sock`. The v0.1 `/status` endpoint still accepts agent progress reports. No push notifications are sent.

## Envelope

```json
{"id":"job-001","parent_id":null,"from":"codex","to":"claude","ctrl":"REQ","topic":"review","codec":"raw","payload":"Check the summary.","raw_tokens":5,"sent_tokens":5}
```

- **Address**: `from`, `to`, `topic`. Identifiers are case-sensitive. `hub` is reserved for Hub.
- **Data**: `payload` (maximum 48,000 UTF-8 bytes), `codec` (`raw` or `crow-v0`), and nonnegative wire token counts.
- **Control**: `REQ`, `ACK`, `NACK`, `BUSY`, `DONE`, `INTERRUPT`. Responses carry a different `id`, the original request's `id` as `parent_id`, reversed addresses, and the same topic. `INTERRUPT` records a control event and does not kill a CLI process in this release.

POST one JSON envelope to `/bus` with `Content-Type: application/json`. A 204 response confirms storage. IDs are idempotent when the entire envelope matches. Hub stores and acknowledges requests addressed to it without launching agents or commands. An external agent polls:

```sh
printf 'Authorization: Bearer %s\n' "$(cat "$HOME/.corvus/bus/token")" |
  curl -fsS -H @- 'http://127.0.0.1:7777/bus?agent=claude&after=0'
curl -fsS --unix-socket "$HOME/.corvus/bus/hub.sock" 'http://localhost/bus?agent=claude&after=0'
```

The response contains up to 50 records with `sequence`, `attempt`, and `envelope`. Keep the maximum seen sequence as a cursor. Requests sent between external agents that have no ACK, NACK, or DONE become visible again after 15 and 30 seconds. When the third attempt expires, the request turns red as `timeout`. An ACK stops retries and allows five minutes for a final response. A timeout, DONE or NACK is terminal. An agent should deduplicate by envelope ID and avoid repeating side effects on retries. Managed CLI agents use the local runner timeout and get a NACK node if they fail.

HTTP bus requests require a bearer token in the owner-readable file `~/.corvus/bus/token`. Unix socket requests use the owner-only directory as their access boundary. Authorized local clients share one trust domain and can post as external agents. Hub reserves its own identity and managed runner responses. Browser-origin requests and unexpected Host headers are rejected. `/status` on loopback retains its v0.1 behavior.

An optional tailnet listener binds only to the selected local Tailscale IPv4 address and defaults off. To opt in, set `tailscale_ip` and `tailscale_agents = ["nightfall"]` in the `[bus]` section of `hub.toml`, then restart Hub. It creates a separate credential in `~/.corvus/bus/agent-nightfall.token`. The tailnet client must use that credential and its own identity as the POST sender or inbox recipient. The loopback credential cannot be used on the tailnet. Hub does not change Tailscale settings.

## Graph and local import

The database uses WAL and foreign keys. Nodes include `agent`, `chat`, `message`, `task`, `file`, `reminder`, and `note`. Edges describe containment, spawning, responses, work, and references. When the graph is unfiltered, it shows the latest 400 nodes.

Run `scripts/import-brain.py --help` for CLI and export importers. Import local sessions only when you want their text in the graph. Use `--db /path/to/brain.db` before the subcommand for a test store. Examples:

```sh
scripts/import-brain.py claude
scripts/import-brain.py codex
scripts/import-brain.py claude-web ~/Downloads/claude-export.zip
scripts/import-brain.py chatgpt ~/Downloads/chatgpt-export.zip
scripts/import-brain.py github owner/repo --author agent-login
```

No transcript is uploaded during import. Sending a prompt, invoking Express, or asking for an agent review sends the relevant text to the indicated provider.
