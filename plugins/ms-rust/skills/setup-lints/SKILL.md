---
name: setup-lints
description: Add the Microsoft Pragmatic Rust Guidelines lint set ([lints.rust] and [lints.clippy]) to a Rust package or workspace Cargo.toml, then run cargo clippy.
disable-model-invocation: true
argument-hint: "[path/to/Cargo.toml]"
---

# Set up the Microsoft lint set

The reference lint set is in `${CLAUDE_SKILL_DIR}/lints.toml` (Microsoft's text, verbatim). Read it first.

## Steps

1. Find the target manifest: `$ARGUMENTS` if given, otherwise the `Cargo.toml` at the root of the current project.
2. Workspace or package?
   - The manifest has a `[workspace]` table: put the lints under `[workspace.lints.rust]` and `[workspace.lints.clippy]`, then add `[lints]` with `workspace = true` to every member crate's `Cargo.toml` that does not have it yet.
   - Otherwise: put them under `[lints.rust]` and `[lints.clippy]` in the package manifest.
3. Existing lint tables: merge, never duplicate a key. When the project already sets a lint to another level, keep the project's value and list it in the report. Keep the comments of `lints.toml`.
4. Do not change anything else in the manifest.
5. Run `cargo clippy --all-targets` and report:
   - what was added, where;
   - the number of warnings per lint (top 10);
   - kept project overrides.
6. Do not fix the warnings. Offer to do it as a separate step.

## Notes for the report

- The `cargo` group warns about missing package metadata (`description`, `license`, `repository`...). For a private binary, `cargo_common_metadata` can be opted out in the manifest.
- `correctness` is `deny` by default in clippy; this lint set lowers it to `warn`, as Microsoft publishes it. Mention it once, do not change it.
