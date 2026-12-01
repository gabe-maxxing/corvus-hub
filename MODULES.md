# Write a Corvus Hub module

Create `~/.corvus/modules/<id>/module.toml`, then reload manifests in Hub. IDs use lowercase letters, digits, underscores and hyphens. Start with [the btop example](examples/btop/module.toml).

## Manifest

```toml
name = "Example"
version = "0.1.0"
source = "https://github.com/example/tool"
install = ["git", "clone", "--", "https://github.com/example/tool", "checkout"]
start = ["./bin/tool", "--foreground"]
stop = []
status = ["./bin/tool", "status"]
config = "settings.toml"

[settings.interval]
label = "Poll interval"
type = "integer"
default = 15
```

Use a GitHub HTTPS URL, `brew:<formula>` or `cask:<cask>` for `source`. All command fields are argv arrays. Hub uses PATH lookup and no implicit shell. Install runs in the module directory, and start, stop and status use its `checkout/` directory when present. Provide an explicit command interpreter only for local scripts you trust.

A start command should remain in the foreground and handle SIGTERM. Stop first terminates the supervised process, then runs the optional cleanup command. Restart performs stop followed by start. A nonzero unexpected exit is marked as a crash. A status command should return zero for healthy and print a short diagnostic. Hub does not automatically start generic modules.

Settings use one `[settings.<key>]` table per field. Supported types are `boolean`, `string`, `integer` and `number`. Hub displays defaults and saves changes as root-level scalar keys in the module's TOML config. The module reads that file itself. Paths are module-relative, absolute or start with `~/`. Module manifests use a constrained TOML subset with bare keys, normal table headers, JSON-compatible double-quoted strings, scalar values, and single-line arrays of strings. Complex TOML belongs in a dedicated editor.

Fork requires an authenticated `gh`, a GitHub source and a stopped module. Hub verifies the parent, clones the fork into a staging directory, switches the checkout and updates the manifest. The prior checkout is kept in an `upstream-<id>` sibling directory.

Hub commands run as your macOS user and inherit local access. Start only commands you have reviewed. A module that emits notifications must check for explicit `NOTIFY=on` and the absence of `~/.corvus/notify.off`. All v0.1 Hub commands receive `NOTIFY=off`.
