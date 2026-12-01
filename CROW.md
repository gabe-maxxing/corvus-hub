# Crow v0 and experiments

Crow v0 is a reversible, text-to-text wire codec. The common dictionary and the Codex, Claude, Grok and DeepSeek extensions are in `Sources/CorvusHub/Crow.swift`. The wire format replaces matched phrases with `~` followed by an uppercase dictionary index and escapes literal tildes as `~~`. Decode using the **recipient's** dictionary. Unrecognized codes are preserved as literal text. Keep dictionary order stable under this protocol version.

Hub stores raw text and Crow wire text separately. It decodes before invoking a managed agent. Estimated wire tokens are `ceil(UTF-8 bytes / 4)`. Provider token counts reflect the expanded prompt when available. The experiment measures wire savings and robustness.

For an experiment, delegates are assigned raw or Crow per run. Noise replaces a random subset of Crow characters, at a requested rate from 0% to 90%, without replacement. The dashboard aggregates raw/Crow runs per agent, plots estimated savings, and exports one CSV row per task. The current generic check combines lossless round-trip and a `CHECK OK` output marker. This check tests the transport and response marker.

## Observed demo

The CLI demo sent the same simple arithmetic request to Codex and Claude. Both returned the answer, and Hub stored ACK/DONE, a synthesized reply, and both experiment rows. In the verified live run at 0% noise, Codex's raw arm used **26 → 26** estimated wire tokens and Claude's Crow arm used **26 → 11**. Both checks passed. The run covers one prompt across two agents.

Use **Run local demo** in Hub for deterministic fixtures, or run the packaged executable with `--demo-agents --live` and a temporary `CORVUS_HUB_HOME` to use CLI subscriptions. Long-running repeated noise trials and task-specific output grading are future work. Keep demo data out of research samples.

## Noise checks

The local harness ran one Crow sample at each of 0%, 15%, 45%, and 90% replacement. The 0% Crow sample passed. All three corrupted Crow samples failed the round-trip-plus-marker check. All four raw controls passed. A separate live run at 90% produced ACKs from both agents. The raw control passed and the Crow sample failed. The checks cover one prompt, a deterministic harness and two live comparisons.

```sh
CORVUS_HUB_HOME="$(mktemp -d)" \
  'dist/Corvus Hub.app/Contents/MacOS/CorvusHub' --demo-agents --noise 90
```
