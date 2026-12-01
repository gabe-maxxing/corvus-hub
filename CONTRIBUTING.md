# Contributing to Corvus Hub

Everyone is welcome to help port Corvus Hub. Contributions are licensed under the repository's [MIT license](LICENSE).

1. Pick a [Linux issue](https://github.com/gabe-maxxing/corvus-hub/issues?q=is%3Aissue+is%3Aopen+label%3Alinux). Comment with the scope you intend to cover and coordinate with anyone already working on it.
2. Read [the Linux plan](linux/LINUX_PLAN.md), [BUS.md](BUS.md) and [CROW.md](CROW.md) when your change touches shared state. Extract `linux/corvus-linux-seed.zip` into a scratch checkout for the proposed Rust layout.
3. Keep changes focused. Prefer clear names and typed adapter boundaries. Run `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets -- -D warnings`, and `cargo test --workspace` for Rust work. Use an isolated data directory and fixtures first. For Swift changes run `./scripts/build-app.sh` and macOS CI.
4. Open a PR linking the issue. Describe the behavior, include the exact test commands and results, and document platform or permission requirements. Keep tokens, personal logs and live databases outside the PR. Update any protocol docs and fixtures that your change affects.

For work that needs Ubuntu or Wayland hardware, record the distro, compositor and device capabilities tested. Open a draft PR early when the boundary between two modules is unsettled.
