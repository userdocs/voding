# Repository & Cross-Project Instructions

## Repository-Specific Context

- Always read [repo-context.md](../.agents/rules/repo-context.md) (and [MEMORY.md](../MEMORY.md) when present) first for sub-project layout, downstream target repositories, unit test gates, and lint overrides.
- Canonical shared guidelines live in [AGENTS.md](../AGENTS.md), and cross-tool model routing, orchestration, and MCP efficiency rules live in [model-routing.md](../.agents/rules/model-routing.md).
- When asked to audit a script against its intended behaviour (or via `/audit`), follow [SKILL.md](../.agents/skills/script-audit/SKILL.md) strictly (Phases 0–4, then **STOP**; run Phase 5 only on an explicit `run phase 5` reply).

## Process, Change Integrity & Modular Progression

- Read the relevant files, `.agents/rules/repo-context.md`, `MEMORY.md`, sub-project `changelog.md` (when present), and tests before editing; follow requested phases in order and stop at defined gates.
- Keep communication direct and technical (no pandering or persona prose), and sanitize all tracked docs (`[OWNER]/[REPO]` placeholders, no secrets or local machine paths).
- Scope edits strictly to the prompt: preserve public behaviour and deliberate prior decisions, avoid unrequested refactors or single-use helpers, and prefer correcting/reverting recent regressions at their root over adding workarounds.
- Work in small, modular stages and verify every claim with fresh command execution and exit-code checks.

## Bash Scripting

- Target Bash 4.x+ on Linux (Alpine, Debian/Ubuntu). Always use `#!/bin/bash` and `.bash` for new Bash scripts (unless `.agents/rules/repo-context.md` notes an existing extensionless script or `.sh` file).
- Prefer `${BASH_SOURCE[0]}` over `$0`; always quote expansions (`"${var}"`); use `lowercase` for script-local variables and `UPPERCASE` only for exported environment/Make/Docker/GitHub Actions variables.
- Use `printf '%s'` for printing literal strings and `printf '%b'` for escape sequences. **Never use `echo`.**
- Avoid global `set -euo pipefail`; check exit codes explicitly per function/command and return actionable error messages.
- Validate modified scripts via `bash tools/dev/verify.bash` (`bash -n`, `shellcheck -s bash` honoring `SHELLCHECK_OPTS="-e SC2034,SC1091"`, and `shfmt -d -bn -ci -sr -i 0`, plus the sub-project's `unit_*` gate).
- Respect `.editorconfig` across all files (UTF-8, LF line endings, final newline, tabs for shell scripts, 2-space indentation for `.md`, `.json`, `.yml`, and `.yaml`).
- For Bash/shell questions, consult [mywiki.wooledge.org](https://mywiki.wooledge.org) or [BashFAQ](https://mywiki.wooledge.org/BashFAQ) first; cite verified links only.

## GitHub Workflows

- In reusable workflows, jobs that consume outputs from upstream jobs **must** include those producer jobs in their `needs` section to prevent null variables.
- Use current, pinned GitHub Actions versions and preserve `zizmor` security compliance.
- Track CLI-dispatched workflow runs via `gh run list` and `gh run watch` (as `gh workflow run` does not return a bare numeric run ID directly).

## Cross-Project Script Rules

- **`actions/qbt_docker/action.bash`**: Standalone source for `userdocs/actions` (`qbt_docker/action.yml`). Keep top-level constants (`container_name`, `non_root_*`, `workspace`) locked `readonly` only under `if [[ ${BASH_SOURCE[0]} == "${0}" ]]` so sourcing in `test_action_bash.bash` stays idempotent, and scope `local LC_ALL=C` / `local IFS` inside validation and parsing helpers.
- **`musl-cross-make/patch_verify`**: Standalone source for `help/patch_verify.bash` in `userdocs/musl-cross-make` and `userdocs/qbt-musl-cross-make` (preserve extensionless filename here and run `unit_patch_verify`).
- **`qbittorrent-nox-static/qi.bash`**: Standalone source for `qi.bash` in `userdocs/qbittorrent-nox-static` (Alpine/Debian `/etc/os-release` + `apk`/`dpkg` arch detection, `curl`/`wget` selection, SHA-256 verification, optional `gh attestation verify`, and `unit_qi`).
- **`docker/docker_here.sh`**: Interactive container workspace helper tested by `docker/test_docker_here.bash` (`unit_docker_here`).

---

**References:**
- [mywiki.wooledge.org](https://mywiki.wooledge.org)
- [BashFAQ](https://mywiki.wooledge.org/BashFAQ)
