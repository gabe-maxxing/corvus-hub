# Agent status reports

POST a JSON object to `http://127.0.0.1:7777/status` while Hub is running. Use `Content-Type: application/json` and a request body of at most 16 KiB. Success returns HTTP 204. Invalid objects return 400. A GET to the same URL is a readiness check.

```sh
curl -fsS http://127.0.0.1:7777/status \
  -H 'Content-Type: application/json' \
  --data-binary '{"agent":"Codex","task":"Build Corvus Hub","progress":42,"eta":"15 minutes","credits_left":80}'
```

| Key | Type | Meaning |
| --- | --- | --- |
| `agent` | Required string | Stable display name, 1–64 characters. Reports are keyed case-insensitively. |
| `task` | String or null | Current task, up to 512 characters. |
| `progress` | Number or null | Percentage from 0 to 100. |
| `eta` | String or null | Display-ready ETA, up to 128 characters. |
| `credits_left` | Number or null | Remaining credits in the reporter's units, nonnegative. |

Alternatively, write the same object to a `.json` file under `~/.corvus/status/`. Write a temporary file in the same directory and rename it into place for an atomic update. Hub checks files every two seconds and uses the newest HTTP receipt or file modification time per agent. Reports older than three minutes are marked stale. HTTP reports last for the current Hub session. Omit unknown metrics instead of estimating them.

The server binds to IPv4 loopback, rejects browser-origin requests and accepts reports from local processes without authentication. Report task summaries suitable for displaying on screen.

## Agents menu optional fields

Report `step` as text, `eta_seconds` as remaining seconds, `started_at` as Unix seconds, `tokens_per_minute` as a rate, and `cost` as USD. Keep using `progress` from 0 to 100. A report with a task and progress below 100 can appear in the Agents menu. The menu uses the last matching bus envelope for freshness when one exists.
