# QEMU Action Upgrade — Short Design

## Intent & Why

Promote `actions/qemu/` in `[OWNER]/voding` from an outdated local scratch harness (`qemu.bash`) to a standalone, sourceable Bash implementation of `[OWNER]/actions` (`qemu/action.yml`) with offline mock-driven unit tests, bringing it up to parity with recent downstream `qemu/action.yml` changes (`80f8111`, `9ab7ec0`, and `4a5580a`) and with `actions/qbt_docker/`.

## Goals, Non-Goals, and Anti-Goals

- **Goals**: Port all three recent `qemu/action.yml` updates (`GITHUB_OUTPUT`-only outputs, `X86|X64` + `ARM64` `armel|armhf|armv7` target matching, and 32-bit ARM `binfmt_misc` registration on `ARM64`); replace `actions/qemu/qemu.bash` + scratch `.gitignore` entries with `actions/qemu/action.bash` + `actions/qemu/test_action_bash.bash`; register a `unit_qemu` gate (and include it in `unit`) in `tools/dev/verify.conf.bash`; update `.agents/rules/repo-context.md` and `MEMORY.md`.
- **Non-Goals**: Changing the downstream `qemu/action.yml` architecture regexes (`^(armel|armhf|armv7)$`), package list (`libpipeline1 qemu-user-binfmt binfmt-support`), or output names (`skip_qemu`, `qemu_target`), or modifying `[OWNER]/actions` directly in this task.
- **Anti-Goals**: Global `set -euo pipefail`, `echo`, speculative validation bloat that breaks valid `target_arch` strings, or tests requiring root/live `apt-get`/`systemd` on the host.

## Constraints

- Bash 4.x+, `#!/bin/bash`, tab indentation (`shfmt -s -bn -ci -sr -i 0`), clean `bash -n` and `shellcheck -s bash --severity=warning -e SC2034,SC1091`.
- Sourcing `actions/qemu/action.bash` must be side-effect-free and idempotent (`if [[ ${BASH_SOURCE[0]} == "${0}" ]]`), and `test_action_bash.bash` must run offline as non-root (`1000:1000`) under `bash tools/dev/verify.bash unit_qemu`.

## Approaches Considered

1. **Single sourceable `actions/qemu/action.bash` + offline mock suite `actions/qemu/test_action_bash.bash` (Selected)**: Modular functions (`check_qemu_arch`, `install_qemu_packages`, `register_arm32_binfmt`, `main`) with env-overridable `binfmt` filesystem paths defaulted to `/proc/sys/fs/binfmt_misc/qemu-arm`, `/usr/share/qemu/binfmt.d/qemu-arm.conf`, and `/etc/binfmt.d`. Matches `actions/qbt_docker/` and allows both full-script embedding and per-function testing without root.
2. **Step-subcommand CLI (`qemu.bash check | install | register-binfmt`)**: Mirrors the 4 separate YAML steps in `qemu/action.yml`, but adds subcommand dispatch boilerplate unused when script bodies are synced inline downstream.

## Decided Design

- **Files**: Add `actions/qemu/action.bash` and `actions/qemu/test_action_bash.bash`; remove obsolete `actions/qemu/qemu.bash`, untracked `actions/qemu/{ghenv,ghsummary}.txt` if present, and their `.gitignore` lines; wire `unit_qemu` into `tools/dev/verify.conf.bash`; document in `.agents/rules/repo-context.md` and `MEMORY.md`.
- **Inputs & Outputs**: Accept `runner_arch` (fallback `RUNNER_ARCH`) and `guess_the_arch` (fallback `inputs_target_arch`); write `skip_qemu=true` or `qemu_target=<arch>` to stdout and (when set) `GITHUB_OUTPUT`, and append fenced `bash` summary blocks to stdout and (when set) `GITHUB_STEP_SUMMARY`; drop `GITHUB_ENV` / `to_gh_env`.
- **Execution Flow (`main`)**:
  1. `check_qemu_arch`: Set `skip_qemu=true` on `X86|X64` matching `^((default|amd64|x86|i386|i586|i686).*)$`, or `ARM|ARM64` matching `^((default|aarch64|arm).*)$` unless `runner_arch == ARM64` and `guess_the_arch =~ ^(armel|armhf|armv7)$`; otherwise emit `host_arch` + `qemu_target`.
  2. When `skip_qemu != true`, `install_qemu_packages` runs `sudo apt-get update` and `sudo apt-get install -y libpipeline1 qemu-user-binfmt binfmt-support` with explicit exit-code checks.
  3. When `skip_qemu != true` and `runner_arch == ARM64`, `register_arm32_binfmt` handles `^(armel|armhf|armv7)$`: if `${binfmt_proc_arm}` is absent and `${binfmt_usr_conf}` exists, creates `${binfmt_etc_dir}`, symlinks `qemu-arm.conf`, restarts `systemd-binfmt`, and fails with `[ERROR] <path> is not registered` (exit 1) if `${binfmt_proc_arm}` is still absent.

## Left to the Builder

- Exact mock shim wiring in `actions/qemu/test_action_bash.bash` (`sudo`, `apt-get`, `systemctl`) and safety checks on `GITHUB_OUTPUT` / `GITHUB_STEP_SUMMARY` file targets (rejecting symlinks/newlines consistently with `actions/qbt_docker/`).
