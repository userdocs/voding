# Project Memory: voding

This file serves as a persistent context log for AI assistants to understand the current state, downstream repository contracts, and deliberate technical constraints of `voding`.

## Project State

- **Focus**: Standalone Bash script development, security/bug auditing, and offline mock-driven unit testing for utilities published to `[OWNER]/actions`, `[OWNER]/musl-cross-make`, `[OWNER]/qbt-musl-cross-make`, and `[OWNER]/qbittorrent-nox-static`, alongside standalone Docker workspace tooling (`docker/docker_here.sh`).
- **Current Milestone**: Unified `.agents/` + `AGENTS.md` + `CLAUDE.md` + `GEMINI.md` configuration with Claude & Gemini/Antigravity model routing, MCP efficiency guidance, bounded Phase 0–5 script auditing (`/audit`), and parallel `tools/dev/verify.bash` static + per-subproject unit test gates.

## Key Technical Decisions

- **Upstream-of-Downstream Script Ownership**:
  - `actions/qbt_docker/action.bash` is synced into `[OWNER]/actions` (`qbt_docker/action.yml` `run: |` block). Keep sourcing idempotent (`readonly` locks guarded by `[[ ${BASH_SOURCE[0]} == "${0}" ]]`) so `actions/qbt_docker/test_action_bash.bash` can source functions repeatedly in one shell.
  - `actions/qemu/action.bash` is synced into `[OWNER]/actions` (`qemu/action.yml`). Keep sourcing side-effect-free (`if [[ ${BASH_SOURCE[0]} == "${0}" ]]`) and keep `QEMU_BINFMT_{PROC_ARM,USR_CONF,ETC_DIR}` env overrides defaulted to Ubuntu system paths so `actions/qemu/test_action_bash.bash` can exercise `ARM64` 32-bit ARM `binfmt_misc` registration offline as non-root.
  - `musl-cross-make/patch_verify` is synced into `[OWNER]/musl-cross-make` and `[OWNER]/qbt-musl-cross-make` as `help/patch_verify.bash`. Keep its extensionless filename `musl-cross-make/patch_verify` here so `musl-cross-make/test-suite/run_tests.bash` resolves it unchanged.
  - `qbittorrent-nox-static/qi.bash` is synced into `[OWNER]/qbittorrent-nox-static` (`qi.bash`) and tested offline by `qbittorrent-nox-static/test_qi.bash`.
- **Fast Static Default Gates + Scoped Sub-Project Unit Gates**:
  - `tools/dev/verify.conf.bash` runs `syntax`, `shellcheck`, and `shfmt` by default (covering `*.bash`, `*.sh`, and extensionless `musl-cross-make/{patch_verify,simple_source}`), while exposing `unit_qbt_docker`, `unit_qemu`, `unit_docker_here`, `unit_patch_verify`, `unit_simple_source`, `unit_qi`, and `unit` as named gates so single-subproject edits do not pay the cost of unrelated suites unless requested.
  - On non-Linux hosts (e.g., Windows Git Bash) when Docker is available, `verify.conf.bash` runs unit suites inside a cached `ubuntu:26.04` image as non-root `1000:1000` so symlink (`[[ -L ]]`) and unreadable/unwritable (`chmod 000`) assertions behave identically to Linux CI.

## Deliberate Decisions

- **Shared model-routing and delegation templates**: `.agents/rules/model-routing.md`, `.agents/skills/script-audit/SKILL.md`, `.claude/agents/{Explore,implementer,reviewer}.md`, `.claude/commands/audit.md`, `.claude/settings.json`, `CLAUDE.md`, `GEMINI.md`, `.github/prompts/audit.prompt.md`, and `tools/dev/verify.bash` are shared across `[OWNER]` repositories and must remain byte-identical; repository-specific customization belongs strictly in `tools/dev/verify.conf.bash` and `.agents/rules/repo-context.md`.
- **Preserve extensionless filenames in `musl-cross-make/`**: `musl-cross-make/patch_verify` and `musl-cross-make/simple_source` intentionally omit `.bash` in this repository and are explicitly included in `verify.conf.bash` and `.pre-commit-config.yaml` file lists.
- **Exclude legacy `generic/delete_workflow_runs.sh` from `shfmt`**: `generic/delete_workflow_runs.sh` is a legacy 4-space indented `.sh` helper; validate it with `bash -n` and `shellcheck`, not `shfmt`, while keeping `docker/docker_here.sh` under `shfmt`.
- **Locale and `IFS` scoping in `actions/qbt_docker/action.bash`**: Validation, tokenization, `WORKDIR`, and OS-detection functions intentionally set `local LC_ALL=C` and `local IFS` rather than mutating global `LC_ALL`/`IFS` when sourced.

## Recent Changes (2026-12-25)

- **Ported unified AI/dev tooling from `[OWNER]/musl-cross-make`**: Added byte-identical `.agents/rules/model-routing.md`, `.agents/skills/script-audit/SKILL.md`, `.claude/agents/{Explore,implementer,reviewer}.md`, `.claude/commands/audit.md`, `.claude/settings.json`, `CLAUDE.md`, `GEMINI.md`, `.github/prompts/audit.prompt.md`, and `tools/dev/verify.bash`; added `AGENTS.md`, `.github/copilot-instructions.md`, `.editorconfig`, `.pre-commit-config.yaml`, `MEMORY.md`, `.agents/rules/repo-context.md`, and `tools/dev/verify.conf.bash`; narrowed `.gitignore` from `.claude/` to `.claude/settings.local.json` and added `.superpowers/`.
- **Upgraded `actions/qemu/` and ported 32-bit ARM `binfmt` registration from `[OWNER]/actions`**: Replaced the legacy `actions/qemu/qemu.bash` scratch harness with a sourceable `actions/qemu/action.bash` implementation (`GITHUB_OUTPUT`-only outputs, `X86|X64` and `ARM64` `armel|armhf|armv7` matching, `apt-get` package installation, and `ARM64` `qemu-arm.conf` `binfmt_misc` registration/verification) plus offline mocked unit suite `actions/qemu/test_action_bash.bash` (`unit_qemu`).

## Known Gotchas & Constraints

- **I/O**: Never use `echo` in new or modified project Bash scripts; use `printf '%s'` for literal strings and `printf '%b'` for escape sequences.
- **Variables**: Use `lowercase` for script-local variables and `UPPERCASE` only for exported environment, Docker, or GitHub Actions runner variables (`GITHUB_ENV`, `GITHUB_OUTPUT`, `GITHUB_STEP_SUMMARY`, `GITHUB_WORKSPACE`).
- **Privacy**: Sanitize all tracked documentation (`MEMORY.md`, changelogs, rules, comments); use `[OWNER]/[REPO]` placeholders instead of personal paths or tokens.
- **Pre-commit exec bit (Windows)**: New scripts stage as `100644` when `core.fileMode=false`; `.pre-commit-config.yaml` (`make-scripts-executable`) runs `git add --chmod=+x` on `*.bash`, `*.sh`, and `musl-cross-make/{patch_verify,simple_source}`.
- **EditorConfig**: `.md`, `.json`, `.yml`, and `.yaml` use 2-space indentation; shell scripts use tabs (`tab_width = 4`), LF line endings, and final newlines; `*.patch` fixtures preserve whitespace untouched.
