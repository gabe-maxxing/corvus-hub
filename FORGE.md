# App Forge

Open **App Forge** and paste an HTTPS GitHub repository URL. Hub uses the authenticated `gh` account to create the fork (with an optional name), verifies the fork parent, and checks it out below `~/.corvus/forge/`. Existing checkouts are accepted only when their origin is the expected fork.

## Seeding

The checkout gains a `corvus/` folder:

| File | Purpose |
| --- | --- |
| `ARCHITECTURE.md` | Detected build system and top-level inventory from tracked paths |
| `GOALS.md` | User wishes entered when seeding, excluded from Git by default |
| `folder-structure.zip` | ZIP of a text inventory of tracked paths |
| `module.toml` | Source, commands and detected build command |
| `codex.md`, `claude-code.md`, `grok.md` | Agent personas and working instructions |

Build detection checks SwiftPM, Xcode, Cargo, Node and Brewfile indicators. It does not execute build scripts during detection. The source templates are in [forge-templates](forge-templates/).

## Issue to PR

1. **Draft issue** asks the orchestrator to draft the title, scope and acceptance criteria. Edit them and select **Publish issue**. Enable Issues on the fork in GitHub if necessary.
2. Select an issue by number and choose **Build with Codex and review with Claude**. Hub creates a branch, runs Codex in its workspace-write sandbox, stages changes, and sends the full staged diff when it fits the review limit to Claude for a read-only review. Inspect the returned evidence in the diff preview.
3. **Open PR** checks the destination and reviewed tree, then commits and pushes the reviewed branch to the fork. **Merge** checks the currently reviewed commit on GitHub. **Reject** closes the pull request. The graph links the repo, issue, run and PR.
4. **Sync upstream** asks GitHub to sync the fork branch and fetches the result locally. If fast sync encounters conflicts, **Prepare upstream merge** asks Codex to resolve the conflicted files on a local branch and Claude to review the resulting tree. **Open sync PR** is a separate action. A static web artifact under `dist/`, `build/`, or `public/` can be previewed in Hub without network access. Native builds show their command output and diff.

## Verified demo

Forge seeded the [Corvus Stats fork](https://github.com/gabe-maxxing/corvus-stats). The orchestrator drafted [issue #1](https://github.com/gabe-maxxing/corvus-stats/issues/1), Codex built the exporter, and Claude Code reviewed the staged patch. Forge opened [PR #2](https://github.com/gabe-maxxing/corvus-stats/pull/2). The follow-up restricted exported fields and hid Stats UI in exporter mode. The PR remains open for review.

## Stats bridge

The Stats fork publishes opt-in snapshots through `CORVUS_STATS_DIRECTORY`. Hub starts configured Stats module commands with that variable pointed at `~/.corvus/stats`. Set the module's `start` command to the path of a built exporter-enabled Stats executable. The HUD uses fresh Stats CPU, GPU, RAM, disk and network fields when available. It keeps its built-in collectors for CPU, RAM and disk when Stats is absent. An Xcode build of the fork requires full Xcode, which is separate from the Command Line Tools used to build Hub.
