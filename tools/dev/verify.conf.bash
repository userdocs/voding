#!/bin/bash
#
# Verification gates for this repository, sourced by tools/dev/verify.bash.
# Each gate is a gate_<name> function that runs from the repository root in its own subshell;
# its exit code is the result and its output goes to the gate's log.
#
# shellcheck disable=SC2034

gates_default=(syntax shellcheck shfmt)
gates_optional=(unit unit_qbt_docker unit_qemu unit_docker_here unit_patch_verify unit_simple_source unit_qi live_simple_source zizmor)

error_pattern='\[FAIL\]|FAIL:|^ERROR|: error|: line [0-9]+: |^[+-]{3} |^In .* line |SC[0-9]+ \((error|warning)\)|(error|warning|help)\['
summary_pattern='^Tests: [0-9]+, passed: [0-9]+, failed: [0-9]+|Passed:[[:space:]]+[0-9]+'

# NUL-separated tracked and new Bash scripts (including extensionless musl-cross-make scripts)
shell_files() {
	local file found=1
	while IFS= read -r -d '' file; do
		[[ -f ${file} ]] || continue
		printf '%s\0' "${file}"
		found=0
	done < <(git ls-files -z -co --exclude-standard -- '*.bash' '*.sh' 'musl-cross-make/patch_verify' 'musl-cross-make/simple_source')
	return "${found}"
}

# NUL-separated Bash scripts enforced under shfmt (excludes legacy 4-space generic/delete_workflow_runs.sh)
shfmt_files() {
	local file found=1
	while IFS= read -r -d '' file; do
		[[ -f ${file} && ${file} != "generic/delete_workflow_runs.sh" ]] || continue
		printf '%s\0' "${file}"
		found=0
	done < <(git ls-files -z -co --exclude-standard -- '*.bash' 'docker/docker_here.sh' 'musl-cross-make/patch_verify' 'musl-cross-make/simple_source')
	return "${found}"
}

gate_syntax() {
	set -o pipefail
	shell_files | xargs -0 -n 1 bash -n
}

gate_shellcheck() {
	set -o pipefail
	shell_files | xargs -0 -n 1 -P 4 shellcheck -s bash --severity=warning -e SC2034,SC1091
}

gate_shfmt() {
	set -o pipefail
	shfmt_files | xargs -0 shfmt -d -bn -ci -sr -i 0
}

# Run a test suite natively on Linux, or inside a cached non-root Ubuntu container on Windows/non-Linux
# hosts so symlink (-L) and chmod 000 permission tests match Linux CI semantics and fork speed.
run_suite() {
	local suite="${1}" tag="voding-verify:ubuntu-26-04" host_root
	if [[ $(uname -s) == "Linux" ]] || ! command -v docker > /dev/null 2>&1; then
		bash "${suite}"
		return $?
	fi
	host_root="$(pwd -W 2> /dev/null || pwd)"
	if ! docker image inspect "${tag}" > /dev/null 2>&1; then
		printf 'FROM ubuntu:26.04\nRUN apt-get update && apt-get install -y --no-install-recommends git jq patch\n' \
			| docker build -q -t "${tag}" - > /dev/null || return 1
	fi
	MSYS_NO_PATHCONV=1 docker run --rm -u 1000:1000 -e HOME=/tmp -v "${host_root}:/workspace:ro" -w /workspace "${tag}" bash "${suite}"
}

gate_unit_qbt_docker() {
	run_suite actions/qbt_docker/test_action_bash.bash
}

gate_unit_qemu() {
	run_suite actions/qemu/test_action_bash.bash
}

gate_unit_docker_here() {
	run_suite docker/test_docker_here.bash
}

gate_unit_patch_verify() {
	run_suite musl-cross-make/test-suite/run_tests.bash
}

gate_unit_simple_source() {
	run_suite musl-cross-make/test-suite/test_simple_source.bash
}

gate_unit_qi() {
	run_suite qbittorrent-nox-static/test_qi.bash
}

gate_unit() {
	local rc=0 suite
	for suite in \
		actions/qbt_docker/test_action_bash.bash \
		actions/qemu/test_action_bash.bash \
		docker/test_docker_here.bash \
		musl-cross-make/test-suite/run_tests.bash \
		musl-cross-make/test-suite/test_simple_source.bash \
		qbittorrent-nox-static/test_qi.bash; do
		printf '=== %s ===\n' "${suite}"
		run_suite "${suite}" || rc=1
	done
	return "${rc}"
}

gate_live_simple_source() {
	bash musl-cross-make/test-suite/test_simple_source_integration.bash
}

gate_zizmor() {
	if ! command -v zizmor > /dev/null 2>&1; then
		printf 'ERROR: zizmor not found in PATH\n' >&2
		return 1
	fi
	zizmor .github/workflows
}
