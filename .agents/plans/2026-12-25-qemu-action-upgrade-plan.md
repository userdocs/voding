# QEMU Action Upgrade Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the legacy `actions/qemu/qemu.bash` scratch harness in `[OWNER]/voding` with a sourceable `actions/qemu/action.bash` implementation of `[OWNER]/actions` (`qemu/action.yml`), an offline mocked unit test suite (`actions/qemu/test_action_bash.bash`), and `unit_qemu` verification gate integration.

**Architecture:** `actions/qemu/action.bash` structures the composite action into focused functions (`check_qemu_arch`, `install_qemu_packages`, `register_arm32_binfmt`, `main`) guarded by `if [[ ${BASH_SOURCE[0]} == "${0}" ]]`. Hardcoded `binfmt` filesystem paths default to production Ubuntu paths via env-overridable variables so `actions/qemu/test_action_bash.bash` can test every branch offline as non-root (`1000:1000`) using `PATH`-mocked `sudo`, `apt-get`, and `systemctl`.

**Tech Stack:** Bash 4.x+, `shellcheck`, `shfmt`, `tools/dev/verify.bash` (Docker `ubuntu:26.04` non-root runner on Windows hosts).

**Spec:** `.agents/plans/2026-12-25-qemu-action-upgrade-design.md`

## Global Constraints

- Shebang `#!/bin/bash`, `.bash` extension, tab indentation (`shfmt -s -bn -ci -sr -i 0`), LF line endings, final newline; 2-space indentation for `.md` files.
- Never use `echo` or global `set -euo pipefail`; use `printf '%s'` / `printf '%b'` and explicit per-command exit checks.
- Preserve downstream `qemu/action.yml` patterns and package names verbatim: `X86 | X64` regex `^((default|amd64|x86|i386|i586|i686).*)$`, `ARM | ARM64` regex `^((default|aarch64|arm).*)$` with `ARM64` exclusion `^(armel|armhf|armv7)$`, packages `libpipeline1 qemu-user-binfmt binfmt-support`, and outputs `skip_qemu` / `qemu_target` via `GITHUB_OUTPUT` + `GITHUB_STEP_SUMMARY` only (no `GITHUB_ENV`).
- Sanitize all tracked docs (`MEMORY.md`, `.agents/rules/repo-context.md`, comments) using `[OWNER]/[REPO]` placeholders — no local machine paths or personal identifiers.

## Review Focus

1. **Unset or unsafe `GITHUB_OUTPUT` / `GITHUB_STEP_SUMMARY` targets**: Running locally with `GITHUB_OUTPUT` / `GITHUB_STEP_SUMMARY` unset must still emit outputs to stdout without failing, while symlinked/non-regular/unwritable file paths or newline-containing `runner_arch`/`guess_the_arch` values must fail cleanly with `[ERROR]` and exit `1`.
2. **`ARM64` vs `ARM` 32-bit target split**: `ARM64` with `armel`, `armhf`, or `armv7` must not skip QEMU and must register `qemu-arm` `binfmt`, whereas `ARM64` with `aarch64`/`arm64`/`default` and 32-bit `ARM` with `armv7` must set `skip_qemu=true`.
3. **`ARM64` emulating non-ARM targets (`amd64`, `riscv64`, or empty `target_arch`)**: Must install QEMU packages (`skip_qemu` unset) while `register_arm32_binfmt` returns `0` as a no-op without checking `/proc/sys/fs/binfmt_misc/qemu-arm`.
4. **`ARM64` `binfmt` registration states**: Already-registered `${binfmt_proc_arm}` skips `sudo` symlink/restart (`rc=0`); unregistered + `${binfmt_usr_conf}` present symlinks `${binfmt_etc_dir}/qemu-arm.conf` and restarts `systemd-binfmt`; still-missing `${binfmt_proc_arm}` (either missing `${binfmt_usr_conf}` or `systemd-binfmt` failing to populate proc) logs `[ERROR] <path> is not registered` to stderr and exits `1`.
5. **Idempotent sourcing & external command failures**: Sourcing `actions/qemu/action.bash` multiple times in one shell must not execute `main` or fail on `readonly` locks, and non-zero exits from `sudo apt-get update`, `sudo apt-get install`, `sudo mkdir`, `sudo ln`, or `sudo systemctl` must propagate failure (`rc=1`) immediately.

---

### Task 1: Implement `actions/qemu/action.bash` and `actions/qemu/test_action_bash.bash`

**Files:**
- Create: `actions/qemu/action.bash`
- Create: `actions/qemu/test_action_bash.bash`

**Interfaces:**
- Environment inputs read by `actions/qemu/action.bash`:
  - `runner_arch="${runner_arch:-${RUNNER_ARCH:-}}"`
  - `guess_the_arch="${guess_the_arch:-${inputs_target_arch:-}}"`
  - `binfmt_proc_arm="${QEMU_BINFMT_PROC_ARM:-/proc/sys/fs/binfmt_misc/qemu-arm}"`
  - `binfmt_usr_conf="${QEMU_BINFMT_USR_CONF:-/usr/share/qemu/binfmt.d/qemu-arm.conf}"`
  - `binfmt_etc_dir="${QEMU_BINFMT_ETC_DIR:-/etc/binfmt.d}"`
- Functions defined in `actions/qemu/action.bash`:
  - `log_info(msg)`, `log_error(msg)` (stderr), `log_debug(msg)`
  - `validate_gh_file_target(file_path, label) -> 0|1` (rejects symlinks, non-regular files except `/dev/null`, missing/unwritable parent dirs, unwritable existing files)
  - `validate_inputs() -> 0|1` (rejects CR/LF in `runner_arch` and `guess_the_arch`; validates `GITHUB_OUTPUT` and `GITHUB_STEP_SUMMARY` via `validate_gh_file_target`)
  - `to_gh_output(kv) -> 0|1` (rejects CR/LF or missing `KEY=VAL` name; appends to `GITHUB_OUTPUT` when non-empty; prints `kv` to stdout)
  - `log_summary(line) -> 0|1` (prints fenced ```` ```bash ```` block to stdout and appends to `GITHUB_STEP_SUMMARY` when non-empty)
  - `check_qemu_arch() -> 0|1` (sets global `skip_qemu` and `qemu_target`; emits `skip_qemu=true` or `host_arch`/`qemu_target` to summary and `GITHUB_OUTPUT`)
  - `install_qemu_packages() -> 0|1` (`sudo apt-get update` then `sudo apt-get install -y libpipeline1 qemu-user-binfmt binfmt-support`)
  - `register_arm32_binfmt() -> 0|1` (on `qemu_target =~ ^(armel|armhf|armv7)$`: if `[[ ! -e ${binfmt_proc_arm} && -f ${binfmt_usr_conf} ]]`, runs `sudo mkdir -p "${binfmt_etc_dir}"`, `sudo ln -sfn "${binfmt_usr_conf}" "${binfmt_etc_dir}/qemu-arm.conf"`, `sudo systemctl restart systemd-binfmt`; then requires `[[ -e ${binfmt_proc_arm} ]]` or calls `log_error "${binfmt_proc_arm} is not registered"` and returns `1`)
  - `main() -> 0|1` (`validate_inputs`, `check_qemu_arch`, and when `skip_qemu != true`: `install_qemu_packages`, plus `register_arm32_binfmt` when `runner_arch == ARM64`)
- Test suite output contract (`actions/qemu/test_action_bash.bash`): prints `Passed: <N>` and `Failed: <M>` summary lines matching `summary_pattern` in `tools/dev/verify.conf.bash`, exiting `0` iff `fail_count == 0`.

- [ ] **Step 1: Write `actions/qemu/test_action_bash.bash` covering all matrix cases and Review Focus items**

Create `actions/qemu/test_action_bash.bash` using `mktemp -d` + `EXIT` cleanup and `PATH` shims for `sudo`, `apt-get`, and `systemctl` (recording calls to `${tmp_dir}/cmd.log`, executing real `mkdir`/`ln` through the `sudo` shim, and toggling `${tmp_dir}/proc_qemu_arm` creation in the `systemctl` shim via a mock env flag). Assert both exit code and output/file state in every test:
1. `X64` + `amd64`, `x86_64`, `i386`, `i686`, `default` -> `rc=0`, `GITHUB_OUTPUT` contains `skip_qemu=true`, `cmd.log` empty, `GITHUB_ENV` untouched.
2. `X86` + `i586` -> `rc=0`, `skip_qemu=true`, `cmd.log` empty.
3. `X64` + `arm64`, `armv7`, and `""` (empty `target_arch`) -> `rc=0`, `GITHUB_OUTPUT` contains `qemu_target=<arch>`, `GITHUB_STEP_SUMMARY` contains `host_arch=X64` and `qemu_target=<arch>`, `cmd.log` records `apt-get update` and `apt-get install -y libpipeline1 qemu-user-binfmt binfmt-support` only (no `binfmt` steps).
4. `ARM64` + `aarch64`, `arm64`, `default` -> `rc=0`, `skip_qemu=true`, `cmd.log` empty.
5. `ARM` (32-bit host) + `armv7`, `armv7l`, `armhf` -> `rc=0`, `skip_qemu=true`, `cmd.log` empty.
6. `ARM64` + `armel`, `armhf`, `armv7` (proc missing, usr conf present, mock `systemctl` registers proc) -> `rc=0`, `qemu_target=<arch>`, packages installed, `${etc_dir}/qemu-arm.conf` symlink points to `${usr_conf}`, `systemctl restart systemd-binfmt` called.
7. `ARM64` + `armv7` when `${binfmt_proc_arm}` already exists -> `rc=0`, packages installed, `mkdir`/`ln`/`systemctl` skipped.
8. `ARM64` + `armv7` when `${binfmt_usr_conf}` is missing and `${binfmt_proc_arm}` is absent -> `rc=1`, stderr contains `[ERROR] ... is not registered`.
9. `ARM64` + `armv7` when `systemctl restart systemd-binfmt` succeeds (`0`) but `${binfmt_proc_arm}` still does not exist -> `rc=1`, stderr contains `[ERROR] ... is not registered`.
10. `ARM64` + `amd64` and `riscv64` -> `rc=0`, packages installed, `register_arm32_binfmt` is a no-op even when `${binfmt_proc_arm}` is absent.
11. Local invocation with `GITHUB_OUTPUT` and `GITHUB_STEP_SUMMARY` unset -> `rc=0`, prints outputs/summary to stdout without error; symlinked `GITHUB_OUTPUT` or `GITHUB_STEP_SUMMARY` and newline in `inputs_target_arch` -> `rc=1` with `[ERROR]`.
12. `apt-get update`, `apt-get install`, or `systemctl` returning non-zero -> `rc=1` immediately (subsequent commands not run).
13. Sourcing `actions/qemu/action.bash` twice in one subshell does not invoke `main`, leaves `cmd.log` empty, and allows calling `check_qemu_arch` directly.

- [ ] **Step 2: Run `actions/qemu/test_action_bash.bash` to confirm failure before implementation**

Run (via Git Bash): `bash actions/qemu/test_action_bash.bash`
Expected: FAIL (`actions/qemu/action.bash: No such file or directory` / non-zero exit).

- [ ] **Step 3: Implement `actions/qemu/action.bash`**

Implement the interfaces specified above using `local LC_ALL=C` inside regex/validation helpers, explicit `|| return 1` error handling with actionable `log_error` messages, and `if [[ ${BASH_SOURCE[0]} == "${0}" ]]; then main "$@"; fi`. Format both scripts with `shfmt -w -s -bn -ci -sr -i 0 actions/qemu/action.bash actions/qemu/test_action_bash.bash`.

- [ ] **Step 4: Run the test suite and static linters**

Run (via Git Bash): `bash actions/qemu/test_action_bash.bash && bash tools/dev/verify.bash`
Expected: All `test_action_bash.bash` assertions PASS (`Failed: 0`, exit `0`) and `PASS syntax`, `PASS shellcheck`, `PASS shfmt`.

---

### Task 2: Retire legacy scratch files, wire `unit_qemu` gate, and update repository docs

**Files:**
- Delete: `actions/qemu/qemu.bash` (plus untracked `actions/qemu/ghenv.txt` and `actions/qemu/ghsummary.txt` if present)
- Modify: `.gitignore`
- Modify: `tools/dev/verify.conf.bash`
- Modify: `.agents/rules/repo-context.md`
- Modify: `MEMORY.md`

**Interfaces:**
- Consumes: `actions/qemu/test_action_bash.bash` from Task 1.
- Produces: `gate_unit_qemu` in `tools/dev/verify.conf.bash` (`bash tools/dev/verify.bash unit_qemu`) and inclusion of `actions/qemu/test_action_bash.bash` in `gate_unit`.

- [ ] **Step 1: Remove obsolete scratch harness and `.gitignore` entries**

Delete `actions/qemu/qemu.bash` and local untracked `actions/qemu/{ghenv,gheout,ghsummary}.txt` files. Remove the `# Local action scratch outputs` block (`actions/qemu/ghenv.txt`, `actions/qemu/gheout.txt`, `actions/qemu/ghsummary.txt`) from `.gitignore`.

- [ ] **Step 2: Register `unit_qemu` in `tools/dev/verify.conf.bash`**

Add `unit_qemu` to `gates_optional` right after `unit_qbt_docker`, add:
```bash
gate_unit_qemu() {
	run_suite actions/qemu/test_action_bash.bash
}
```
and add `actions/qemu/test_action_bash.bash` to the `for suite in ...` loop in `gate_unit()`.

- [ ] **Step 3: Update `.agents/rules/repo-context.md` and `MEMORY.md`**

- In `.agents/rules/repo-context.md`: update the `actions/qemu/` bullet to document `actions/qemu/action.bash` and `actions/qemu/test_action_bash.bash` (`unit_qemu`), and update the `Gates` bullet to list `unit_qemu` (all 6 offline suites).
- In `MEMORY.md`: add `actions/qemu/action.bash` under `Upstream-of-Downstream Script Ownership`, include `unit_qemu` in `Fast Static Default Gates + Scoped Sub-Project Unit Gates`, and add a sanitized `Recent Changes (2026-12-25)` bullet noting the `actions/qemu/` upgrade and 32-bit ARM `binfmt` registration port from `[OWNER]/actions`.

- [ ] **Step 4: Run full verification gates (`syntax`, `shellcheck`, `shfmt`, `unit_qemu`, `unit`)**

Run (via Git Bash): `bash tools/dev/verify.bash syntax shellcheck shfmt unit_qemu`
Expected: `PASS syntax`, `PASS shellcheck`, `PASS shfmt`, `PASS unit_qemu` (all exit `0`), and `git status` shows clean tracked changes with executable mode (`git add --chmod=+x actions/qemu/action.bash actions/qemu/test_action_bash.bash` if staging on Windows).
