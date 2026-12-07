# ms-rust: Microsoft Pragmatic Rust Guidelines for Claude Code

A Claude Code plugin built from Microsoft's [Pragmatic Rust Guidelines](https://microsoft.github.io/rust-guidelines). It contains:

| Component | Name in Claude Code | What it does |
|---|---|---|
| Skill | `ms-rust:ms-rust` | Loaded automatically before Claude writes or reviews Rust code. Points Claude to the guideline files that match the task. |
| Skill (command) | `/ms-rust:setup-lints` | Adds Microsoft's `[lints.rust]` and `[lints.clippy]` set to your `Cargo.toml`, then runs `cargo clippy`. |
| Subagent | `ms-rust:rust-reviewer` | Read-only review of Rust code, findings reported with guideline ids (`M-...`). |

The plugin version is the date of the guidelines (`It was last generated on:` in Microsoft's `all.txt`), e.g. `2026.11.30`.

Companion article: [40tude.fr](https://www.40tude.fr/docs/06_programmation/rust/019_ms_rust/ms_rust.html).

## Install

In Claude Code (2.1.275 or later, one step):

```text
/plugin install ms-rust --marketplace 40tude/ms_rust_skill
```

Or in two steps (any version):

```text
/plugin marketplace add 40tude/ms_rust_skill
/plugin install ms-rust@40tude
```

Or from a terminal:

```powershell
claude plugin marketplace add 40tude/ms_rust_skill
claude plugin install ms-rust@40tude
```

If you installed the old version by hand, delete `~/.claude/skills/ms-rust` (Windows: `%USERPROFILE%\.claude\skills\ms-rust`).

## Use

- Write Rust as usual: the skill loads on its own. Compliant files start with `// Rust guideline compliant <guidelines date>`.
- `/ms-rust:setup-lints` once per project (optional, recommended).
- "Review this crate with rust-reviewer" for an audit.

## Update

```text
/plugin marketplace update 40tude
```

## Maintainer: rebuild from a new all.txt

```powershell
./tools/build.ps1 -Download      # fetch all.txt, split, generate SKILL.md, set version
./tools/build.ps1 -Revision 1    # plugin fix without a new all.txt: version 2026.11.30.1
```

Then review `git diff`, commit, push. Hints for new sections go in `$ReadWhen` in `tools/build.ps1`; the build warns when one is missing.

`legacy/` keeps the 2025-2026 version (`new-skill.ps1`, hand-copied skill) for reference.

## License

The guideline texts are (c) Microsoft Corporation, MIT license: see `plugins/ms-rust/LICENSE-guidelines.md`.
