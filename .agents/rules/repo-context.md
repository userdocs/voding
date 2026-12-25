---
trigger: always_on
---

# Repository Context — `voding`

`userdocs/voding` is the standalone Bash script development, security/correctness auditing, and unit-test workbench feeding multiple downstream `userdocs/*` repositories. Scripts are developed, audited, and unit-tested here before being synced into their downstream composite actions or build repositories.

## Sub-Project Layout & Downstream Consumers

Always identify which sub-project owns a script and check its downstream contract before modifying flags, exit codes, environment handling, or sourcing guards:

- **`actions/qbt_docker/`** -> downstream `userdocs/actions` (`qbt_docker/action.yml`):
  - `actions/qbt_docker/action.bash`: Standalone Bash implementation of the Docker Container Builder composite action (`#!/bin/bash`). Locks `container_name`, `non_root_user`, `non_root_uid`, `non_root_gid`, and `workspace` `readonly` **only** inside `if [[ ${BASH_SOURCE[0]} == "${0}" ]]` so sourcing in unit tests remains idempotent; `wd` stays mutable for Dockerfile `WORKDIR` fast-path overrides. Scopes `local LC_ALL=C` and `local IFS` inside validation, command-parsing, env-sanitization, and OS-detection helpers.
  - `actions/qbt_docker/test_action_bash.bash`: Offline black-box and sourced-function unit test suite using mock `docker`/`jq` shims (`unit_qbt_docker`), paired in CI with `.github/workflows/test-qbt-docker-action.yml` live container integration jobs.
  - `actions/qbt_docker/changelog.md`: Sub-project audit and fix changelog for `action.bash`.
- **`actions/qemu/`** -> downstream `userdocs/actions` (`qemu/action.yml`):
  - `actions/qemu/action.bash`: Standalone, sourceable Bash implementation of the QEMU User Static Installer composite action (`#!/bin/bash`), covering host/target architecture skip matching (`GITHUB_OUTPUT`, `GITHUB_STEP_SUMMARY`), `apt-get` installation (`libpipeline1`, `qemu-user-binfmt`, `binfmt-support`), and 32-bit ARM `binfmt_misc` registration (`qemu-arm.conf` -> `/etc/binfmt.d/qemu-arm.conf` + `systemd-binfmt` restart) on `ARM64` hosts for `armel|armhf|armv7`.
  - `actions/qemu/test_action_bash.bash`: Offline black-box and sourced-function unit test suite using mock `sudo`/`apt-get`/`systemctl` PATH shims and env-overridable `binfmt` paths (`unit_qemu`).
- **`docker/`** -> standalone interactive container workspace utility:
  - `docker/docker_here.sh`: Interactive Docker container launcher/attacher (`#!/bin/bash`, kept with `.sh` filename for compatibility; formatted with `shfmt` tabs).
  - `docker/test_docker_here.bash`: Offline unit test suite with stateful mock `docker`/`uname`/`id` PATH shims (`unit_docker_here`).
  - `docker/docker_here_report.md`: Audit report and design notes for `docker_here.sh`.
- **`musl-cross-make/`** -> downstream `userdocs/musl-cross-make` & `userdocs/qbt-musl-cross-make`:
  - `musl-cross-make/patch_verify`: Extensionless `#!/bin/bash` upstream source for `help/patch_verify.bash` in both `musl-cross-make` variants (validates and applies `.patch`/`.diff` sets against git worktree roots or plain directories, rejecting absolute paths, `..` traversal, and symlink traversal). Preserve its extensionless filename in `voding`.
  - `musl-cross-make/simple_source`: Extensionless `#!/bin/bash` GNU mirror release discovery and throughput ranking helper. Preserve its extensionless filename in `voding`.
  - `musl-cross-make/test-suite/run_tests.bash`: Offline unit/integration test suite for `patch_verify` using `musl-cross-make/test-suite/{patches,source-files}/` fixtures (`unit_patch_verify`).
  - `musl-cross-make/test-suite/test_simple_source.bash` (`unit_simple_source`, offline mocked `curl`) and `musl-cross-make/test-suite/test_simple_source_integration.bash` (`live_simple_source`, live network mirror probing).
  - `musl-cross-make/changelog.md`: Sub-project audit and fix changelog for `musl-cross-make/` scripts.
- **`qbittorrent-nox-static/`** -> downstream `userdocs/qbittorrent-nox-static`:
  - `qbittorrent-nox-static/qi.bash`: Standalone quick installer (`#!/bin/bash`) handling Alpine/Debian `/etc/os-release` + `apk`/`dpkg` architecture detection (`armhf` -> `armv7` on Debian vs. `armv6` on Alpine), `curl`/`wget` selection, SHA-256 verification, and optional `gh attestation verify`.
  - `qbittorrent-nox-static/test_qi.bash`: Offline unit test suite mocking `curl`, `wget`, `apk`, `dpkg`, `gh`, and `/etc/os-release` (`unit_qi`).
  - `qbittorrent-nox-static/docs/{aha.bash,docker-aha.bash}`: Documentation terminal-HTML snapshot helpers.
- **`generic/`**:
  - `generic/delete_workflow_runs.sh`: Legacy `gh` CLI helper (`#!/bin/bash`, 4-space indented `.sh` file; linted by `syntax` and `shellcheck`, excluded from `shfmt`).

## Delegation

Repository-specific terms for the routing table in `.agents/rules/model-routing.md`:

- **Hard tasks**: security input validation, `docker` argument whitelisting, symlink/path-traversal checks, and `GITHUB_ENV`/`GITHUB_OUTPUT` sanitization in `actions/qbt_docker/action.bash`; git worktree, 3-way apply, rollback, and `--delete-failed` handling in `musl-cross-make/patch_verify`; container lifecycle and mount/user mapping in `docker/docker_here.sh`; and release resolution, SHA-256, or attestation verification in `qbittorrent-nox-static/qi.bash`.
- **High-risk reviews**: downstream contract compatibility with `userdocs/actions`, `userdocs/{musl-cross-make,qbt-musl-cross-make}`, and `userdocs/qbittorrent-nox-static`; any path validation, symlink rejection, file deletion (`rm`), privilege/UID handling, secret redaction, or `eval`/process execution path; and `.github/workflows/` permissions, tokens, or container execution steps.
- **Gates (`tools/dev/verify.conf.bash`)**:
  - Default gates (`bash tools/dev/verify.bash`): `syntax` (`bash -n`), `shellcheck` (`--severity=warning -e SC2034,SC1091`), and `shfmt` (`-d -bn -ci -sr -i 0` on `*.bash`, `docker/docker_here.sh`, and `musl-cross-make/{patch_verify,simple_source}`).
  - Optional per-subproject unit gates (run the matching gate whenever editing a sub-project): `unit_qbt_docker`, `unit_qemu`, `unit_docker_here`, `unit_patch_verify`, `unit_simple_source`, `unit_qi`, or `unit` (all 6 offline suites). On non-Linux hosts with Docker, unit gates execute inside a non-root (`1000:1000`) `ubuntu:26.04` container so POSIX symlink (`-L`) and `chmod 000` permission assertions behave identically to Linux CI.
  - Optional live/workflow gates: `live_simple_source` (live GNU mirror probing) and `zizmor` (after `.github/workflows/` edits).
- Plans go in `.agents/plans/`, not `docs/`.

## Tests, Changelogs, Memory, and CI Checks

- **Sub-project changelogs**: `actions/qbt_docker/changelog.md` and `musl-cross-make/changelog.md` track audit fixes for their respective sub-projects (do not create root `changelog.md` unprompted; during `/audit`, update the target sub-project's existing `changelog.md` only when one exists for that sub-project).
- **Project memory & audit log**: `MEMORY.md` records cross-project state, downstream sync contracts, and deliberate audit decisions. Read `MEMORY.md` before modifying code, update it after significant architectural changes or deliberate audit decisions, and sanitize all documentation (`[OWNER]/[REPO]` placeholders, no secrets or local machine paths).
- **Lint & formatting (`.pre-commit-config.yaml`, `.editorconfig`, `tools/dev/verify.conf.bash`)**:
  - `SHELLCHECK_OPTS`: `-e SC2034,SC1091` with `--severity=warning` across `*.bash`, `*.sh`, and `musl-cross-make/{patch_verify,simple_source}`.
  - `SHFMT_OPTS`: `-bn -ci -sr -i 0` (`shfmt -s -bn -ci -sr -i 0` when formatting new/modified Bash scripts).
  - `.editorconfig`: UTF-8, LF line endings, final newline, tabs (width 4) for shell scripts, 2 spaces for `.md`, `.json`, `.yml`, and `.yaml`, and preserved whitespace in `*.patch` test fixtures.
