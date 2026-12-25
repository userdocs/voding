#!/bin/bash
#
# Offline unit test suite for actions/qemu/action.bash

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script_path="${script_dir}/action.bash"

tmp_dir="$(mktemp -d)"
trap 'rm -rf -- "${tmp_dir}"' EXIT

mock_bin="${tmp_dir}/bin"
mkdir -p -- "${mock_bin}"

cat > "${mock_bin}/sudo" << 'EOF'
#!/bin/bash
printf 'sudo %s\n' "$*" >> "${MOCK_CMD_LOG}"
if [[ -n ${MOCK_FAIL_CMD:-} && ${1:-} == "${MOCK_FAIL_CMD}" ]]; then
	printf 'mock sudo failure for %s\n' "${1}" >&2
	exit 1
fi
exec "$@"
EOF

cat > "${mock_bin}/apt-get" << 'EOF'
#!/bin/bash
printf 'apt-get %s\n' "$*" >> "${MOCK_CMD_LOG}"
if [[ ${1:-} == "update" && ${MOCK_APT_UPDATE_FAIL:-0} == "1" ]]; then
	printf 'E: mock apt-get update failed\n' >&2
	exit 100
fi
if [[ ${1:-} == "install" && ${MOCK_APT_INSTALL_FAIL:-0} == "1" ]]; then
	printf 'E: mock apt-get install failed\n' >&2
	exit 100
fi
exit 0
EOF

cat > "${mock_bin}/systemctl" << 'EOF'
#!/bin/bash
printf 'systemctl %s\n' "$*" >> "${MOCK_CMD_LOG}"
if [[ ${MOCK_SYSTEMCTL_FAIL:-0} == "1" ]]; then
	printf 'Failed to restart systemd-binfmt.service\n' >&2
	exit 1
fi
if [[ ${1:-} == "restart" && ${2:-} == "systemd-binfmt" && ${MOCK_REGISTER_PROC:-1} == "1" ]]; then
	if [[ -L "${MOCK_BINFMT_ETC_DIR}/qemu-arm.conf" && -f "${MOCK_BINFMT_ETC_DIR}/qemu-arm.conf" ]]; then
		mkdir -p -- "${MOCK_BINFMT_PROC_ARM%/*}"
		: > "${MOCK_BINFMT_PROC_ARM}"
	fi
fi
exit 0
EOF

chmod +x "${mock_bin}/sudo" "${mock_bin}/apt-get" "${mock_bin}/systemctl"

pass_count=0
fail_count=0
case_num=0
last_rc=0
call_dir=""
gh_env_file=""
gh_output_file=""
gh_summary_file=""
cmd_log_file=""
stdout_file=""
stderr_file=""
proc_arm_file=""
usr_conf_file=""
etc_dir=""

_pass() {
	pass_count=$((pass_count + 1))
	printf '  [PASS] %s\n' "$1"
}

_fail() {
	fail_count=$((fail_count + 1))
	printf '  [FAIL] %s: %s\n' "$1" "${2:-assertion failed}" >&2
	if [[ -f ${stderr_file:-} && -s ${stderr_file} ]]; then
		sed 's/^/    stderr: /' "${stderr_file}" >&2
	fi
}

# Run action.bash in an isolated environment with mock sudo/apt-get/systemctl shims.
# Options:
#   --unset-gh-files          Omit GITHUB_OUTPUT and GITHUB_STEP_SUMMARY from environment
#   --symlink-output          Make GITHUB_OUTPUT a symbolic link
#   --symlink-summary         Make GITHUB_STEP_SUMMARY a symbolic link
#   KEY=VAL ...               Extra environment variables passed to action.bash
invoke_script() {
	local unset_gh=false
	local symlink_output=false
	local symlink_summary=false
	local preexist_proc=false
	local no_usr_conf=false
	local -a extra_env=()
	local -a gh_env_args=()

	while (($# > 0)); do
		case "$1" in
			--unset-gh-files)
				unset_gh=true
				shift
				;;
			--symlink-output)
				symlink_output=true
				shift
				;;
			--symlink-summary)
				symlink_summary=true
				shift
				;;
			MOCK_PREEXIST_PROC=1)
				preexist_proc=true
				extra_env+=("$1")
				shift
				;;
			MOCK_NO_USR_CONF=1)
				no_usr_conf=true
				extra_env+=("$1")
				shift
				;;
			*)
				extra_env+=("$1")
				shift
				;;
		esac
	done

	case_num=$((case_num + 1))
	call_dir="${tmp_dir}/case_${case_num}"
	mkdir -p -- "${call_dir}/usr" "${call_dir}/proc"

	gh_env_file="${call_dir}/gh_env"
	gh_output_file="${call_dir}/gh_output"
	gh_summary_file="${call_dir}/gh_summary"
	cmd_log_file="${call_dir}/cmd.log"
	stdout_file="${call_dir}/stdout"
	stderr_file="${call_dir}/stderr"
	proc_arm_file="${call_dir}/proc/qemu-arm"
	usr_conf_file="${call_dir}/usr/qemu-arm.conf"
	etc_dir="${call_dir}/etc_binfmt_d"

	: > "${gh_env_file}"
	: > "${cmd_log_file}"

	if [[ ${no_usr_conf} == false ]]; then
		printf ':qemu-arm:M::\n' > "${usr_conf_file}"
	fi
	if [[ ${preexist_proc} == true ]]; then
		: > "${proc_arm_file}"
	fi

	if [[ ${unset_gh} == false ]]; then
		if [[ ${symlink_output} == true ]]; then
			: > "${call_dir}/real_output"
			ln -s "${call_dir}/real_output" "${gh_output_file}"
		else
			: > "${gh_output_file}"
		fi
		if [[ ${symlink_summary} == true ]]; then
			: > "${call_dir}/real_summary"
			ln -s "${call_dir}/real_summary" "${gh_summary_file}"
		else
			: > "${gh_summary_file}"
		fi
		gh_env_args=(
			GITHUB_OUTPUT="${gh_output_file}"
			GITHUB_STEP_SUMMARY="${gh_summary_file}"
		)
	fi

	env -i \
		HOME="${HOME:-/tmp}" \
		PATH="${mock_bin}:${PATH}" \
		GITHUB_ENV="${gh_env_file}" \
		"${gh_env_args[@]}" \
		QEMU_BINFMT_PROC_ARM="${proc_arm_file}" \
		QEMU_BINFMT_USR_CONF="${usr_conf_file}" \
		QEMU_BINFMT_ETC_DIR="${etc_dir}" \
		MOCK_CMD_LOG="${cmd_log_file}" \
		MOCK_BINFMT_ETC_DIR="${etc_dir}" \
		MOCK_BINFMT_PROC_ARM="${proc_arm_file}" \
		"${extra_env[@]}" \
		bash "${script_path}" > "${stdout_file}" 2> "${stderr_file}"
	last_rc=$?
}

# 1. X64 native targets skip QEMU and never touch GITHUB_ENV
for arch in default amd64 x86_64 x86 i386 i586 i686; do
	invoke_script RUNNER_ARCH=X64 inputs_target_arch="${arch}"
	if [[ ${last_rc} -eq 0 ]] \
		&& [[ $(< "${gh_output_file}") == "skip_qemu=true" ]] \
		&& grep -qxF 'skip_qemu=true' "${gh_summary_file}" \
		&& [[ ! -s ${cmd_log_file} ]] \
		&& [[ ! -s ${gh_env_file} ]]; then
		_pass "X64 skips QEMU for native target '${arch}'"
	else
		_fail "X64 skips QEMU for native target '${arch}'" "rc=${last_rc}, output=$(< "${gh_output_file}")"
	fi
done

# 2. X86 native target skips QEMU via runner_arch/guess_the_arch vars
invoke_script runner_arch=X86 guess_the_arch=i586
if [[ ${last_rc} -eq 0 ]] \
	&& [[ $(< "${gh_output_file}") == "skip_qemu=true" ]] \
	&& [[ ! -s ${cmd_log_file} ]]; then
	_pass "X86 skips QEMU for i586 via runner_arch/guess_the_arch"
else
	_fail "X86 skips QEMU for i586 via runner_arch/guess_the_arch" "rc=${last_rc}"
fi

# 3. X64 foreign or empty target installs QEMU packages without ARM64 binfmt step
for arch in arm64 armv7 ""; do
	invoke_script runner_arch=X64 guess_the_arch="${arch}"
	if [[ ${last_rc} -eq 0 ]] \
		&& [[ $(< "${gh_output_file}") == "qemu_target=${arch}" ]] \
		&& grep -qxF 'host_arch=X64' "${gh_summary_file}" \
		&& grep -qxF "qemu_target=${arch}" "${gh_summary_file}" \
		&& grep -qxF 'sudo apt-get update' "${cmd_log_file}" \
		&& grep -qxF 'sudo apt-get install -y libpipeline1 qemu-user-binfmt binfmt-support' "${cmd_log_file}" \
		&& ! grep -qF 'systemctl' "${cmd_log_file}" \
		&& [[ ! -e ${etc_dir}/qemu-arm.conf ]]; then
		_pass "X64 installs QEMU without binfmt for target '${arch:-<empty>}'"
	else
		_fail "X64 installs QEMU without binfmt for target '${arch:-<empty>}'" "rc=${last_rc}"
	fi
done

# 4. ARM64 native 64-bit targets skip QEMU
for arch in default aarch64 arm64; do
	invoke_script runner_arch=ARM64 guess_the_arch="${arch}"
	if [[ ${last_rc} -eq 0 ]] \
		&& [[ $(< "${gh_output_file}") == "skip_qemu=true" ]] \
		&& [[ ! -s ${cmd_log_file} ]]; then
		_pass "ARM64 skips QEMU for native target '${arch}'"
	else
		_fail "ARM64 skips QEMU for native target '${arch}'" "rc=${last_rc}"
	fi
done

# 5. 32-bit ARM host skips QEMU for 32-bit ARM targets
for arch in armv7 armv7l armhf armel; do
	invoke_script runner_arch=ARM guess_the_arch="${arch}"
	if [[ ${last_rc} -eq 0 ]] \
		&& [[ $(< "${gh_output_file}") == "skip_qemu=true" ]] \
		&& [[ ! -s ${cmd_log_file} ]]; then
		_pass "32-bit ARM host skips QEMU for '${arch}'"
	else
		_fail "32-bit ARM host skips QEMU for '${arch}'" "rc=${last_rc}"
	fi
done

# 6. ARM64 with 32-bit ARM targets installs QEMU and registers qemu-arm binfmt
for arch in armel armhf armv7; do
	invoke_script runner_arch=ARM64 guess_the_arch="${arch}"
	if [[ ${last_rc} -eq 0 ]] \
		&& [[ $(< "${gh_output_file}") == "qemu_target=${arch}" ]] \
		&& grep -qxF 'host_arch=ARM64' "${gh_summary_file}" \
		&& grep -qxF 'sudo apt-get install -y libpipeline1 qemu-user-binfmt binfmt-support' "${cmd_log_file}" \
		&& [[ -L ${etc_dir}/qemu-arm.conf ]] \
		&& [[ $(readlink -- "${etc_dir}/qemu-arm.conf") == "${usr_conf_file}" ]] \
		&& grep -qxF 'sudo systemctl restart systemd-binfmt' "${cmd_log_file}" \
		&& [[ -e ${proc_arm_file} ]]; then
		_pass "ARM64 installs QEMU and registers qemu-arm binfmt for '${arch}'"
	else
		_fail "ARM64 installs QEMU and registers qemu-arm binfmt for '${arch}'" "rc=${last_rc}"
	fi
done

# 7. ARM64 with armv7 skips symlink/restart when /proc/sys/fs/binfmt_misc/qemu-arm already exists
invoke_script MOCK_PREEXIST_PROC=1 runner_arch=ARM64 guess_the_arch=armv7
if [[ ${last_rc} -eq 0 ]] \
	&& grep -qxF 'sudo apt-get install -y libpipeline1 qemu-user-binfmt binfmt-support' "${cmd_log_file}" \
	&& ! grep -qF 'systemctl' "${cmd_log_file}" \
	&& [[ ! -e ${etc_dir}/qemu-arm.conf ]]; then
	_pass "ARM64 armv7 skips binfmt symlink/restart when proc entry already exists"
else
	_fail "ARM64 armv7 skips binfmt symlink/restart when proc entry already exists" "rc=${last_rc}"
fi

# 8. ARM64 with armv7 fails when qemu-arm.conf is missing and proc entry is not registered
invoke_script MOCK_NO_USR_CONF=1 runner_arch=ARM64 guess_the_arch=armv7
if [[ ${last_rc} -eq 1 ]] \
	&& grep -qF "[ERROR] ${proc_arm_file} is not registered" "${stderr_file}" \
	&& ! grep -qF 'systemctl' "${cmd_log_file}"; then
	_pass "ARM64 armv7 fails when usr qemu-arm.conf is missing and proc entry absent"
else
	_fail "ARM64 armv7 fails when usr qemu-arm.conf is missing and proc entry absent" "rc=${last_rc}"
fi

# 9. ARM64 with armv7 fails when systemd-binfmt restart returns 0 without registering proc entry
invoke_script MOCK_REGISTER_PROC=0 runner_arch=ARM64 guess_the_arch=armv7
if [[ ${last_rc} -eq 1 ]] \
	&& grep -qxF 'sudo systemctl restart systemd-binfmt' "${cmd_log_file}" \
	&& grep -qF "[ERROR] ${proc_arm_file} is not registered" "${stderr_file}"; then
	_pass "ARM64 armv7 fails when proc entry remains unregistered after restart"
else
	_fail "ARM64 armv7 fails when proc entry remains unregistered after restart" "rc=${last_rc}"
fi

# 10. ARM64 with non-ARM targets (amd64, riscv64, empty) installs QEMU and treats arm32 binfmt as no-op
for arch in amd64 riscv64 ""; do
	invoke_script runner_arch=ARM64 guess_the_arch="${arch}"
	if [[ ${last_rc} -eq 0 ]] \
		&& [[ $(< "${gh_output_file}") == "qemu_target=${arch}" ]] \
		&& grep -qxF 'sudo apt-get install -y libpipeline1 qemu-user-binfmt binfmt-support' "${cmd_log_file}" \
		&& ! grep -qF 'systemctl' "${cmd_log_file}" \
		&& [[ ! -e ${etc_dir}/qemu-arm.conf ]]; then
		_pass "ARM64 installs QEMU without arm32 binfmt for '${arch:-<empty>}'"
	else
		_fail "ARM64 installs QEMU without arm32 binfmt for '${arch:-<empty>}'" "rc=${last_rc}"
	fi
done

# 11. Local execution with GITHUB_OUTPUT and GITHUB_STEP_SUMMARY unset succeeds and prints to stdout
invoke_script --unset-gh-files runner_arch=X64 guess_the_arch=amd64
if [[ ${last_rc} -eq 0 ]] && grep -qxF 'skip_qemu=true' "${stdout_file}"; then
	_pass "Unset GITHUB_OUTPUT/GITHUB_STEP_SUMMARY works on skip path"
else
	_fail "Unset GITHUB_OUTPUT/GITHUB_STEP_SUMMARY works on skip path" "rc=${last_rc}"
fi

invoke_script --unset-gh-files runner_arch=X64 guess_the_arch=arm64
if [[ ${last_rc} -eq 0 ]] \
	&& grep -qxF 'qemu_target=arm64' "${stdout_file}" \
	&& grep -qxF 'host_arch=X64' "${stdout_file}"; then
	_pass "Unset GITHUB_OUTPUT/GITHUB_STEP_SUMMARY works on install path"
else
	_fail "Unset GITHUB_OUTPUT/GITHUB_STEP_SUMMARY works on install path" "rc=${last_rc}"
fi

# 12. Security validation: symlinked GITHUB_OUTPUT/GITHUB_STEP_SUMMARY and newline injection rejected
invoke_script --symlink-output runner_arch=X64 guess_the_arch=amd64
if [[ ${last_rc} -eq 1 ]] && grep -qF '[ERROR]' "${stderr_file}" && [[ ! -s ${cmd_log_file} ]]; then
	_pass "Rejects symlinked GITHUB_OUTPUT"
else
	_fail "Rejects symlinked GITHUB_OUTPUT" "rc=${last_rc}"
fi

invoke_script --symlink-summary runner_arch=X64 guess_the_arch=amd64
if [[ ${last_rc} -eq 1 ]] && grep -qF '[ERROR]' "${stderr_file}" && [[ ! -s ${cmd_log_file} ]]; then
	_pass "Rejects symlinked GITHUB_STEP_SUMMARY"
else
	_fail "Rejects symlinked GITHUB_STEP_SUMMARY" "rc=${last_rc}"
fi

invoke_script runner_arch=X64 guess_the_arch=$'armv7\nskip_qemu=true'
if [[ ${last_rc} -eq 1 ]] \
	&& grep -qF '[ERROR]' "${stderr_file}" \
	&& [[ ! -s ${gh_output_file} ]] \
	&& [[ ! -s ${cmd_log_file} ]]; then
	_pass "Rejects newline injection in target_arch"
else
	_fail "Rejects newline injection in target_arch" "rc=${last_rc}"
fi

# 13. External command failures stop execution immediately
invoke_script MOCK_APT_UPDATE_FAIL=1 runner_arch=X64 guess_the_arch=arm64
if [[ ${last_rc} -eq 1 ]] \
	&& grep -qxF 'sudo apt-get update' "${cmd_log_file}" \
	&& ! grep -qF 'apt-get install' "${cmd_log_file}"; then
	_pass "apt-get update failure aborts before apt-get install"
else
	_fail "apt-get update failure aborts before apt-get install" "rc=${last_rc}"
fi

invoke_script MOCK_APT_INSTALL_FAIL=1 runner_arch=ARM64 guess_the_arch=armv7
if [[ ${last_rc} -eq 1 ]] \
	&& grep -qxF 'sudo apt-get install -y libpipeline1 qemu-user-binfmt binfmt-support' "${cmd_log_file}" \
	&& ! grep -qF 'systemctl' "${cmd_log_file}"; then
	_pass "apt-get install failure aborts before binfmt registration"
else
	_fail "apt-get install failure aborts before binfmt registration" "rc=${last_rc}"
fi

invoke_script MOCK_FAIL_CMD=ln runner_arch=ARM64 guess_the_arch=armv7
if [[ ${last_rc} -eq 1 ]] && ! grep -qF 'systemctl' "${cmd_log_file}"; then
	_pass "ln failure aborts before systemctl restart"
else
	_fail "ln failure aborts before systemctl restart" "rc=${last_rc}"
fi

invoke_script MOCK_SYSTEMCTL_FAIL=1 runner_arch=ARM64 guess_the_arch=armv7
if [[ ${last_rc} -eq 1 ]] && grep -qF '[ERROR]' "${stderr_file}"; then
	_pass "systemctl restart failure returns rc=1 with [ERROR]"
else
	_fail "systemctl restart failure returns rc=1 with [ERROR]" "rc=${last_rc}"
fi

# 14. Idempotent sourcing does not invoke main or mutate caller IFS
src_log="${tmp_dir}/source_cmd.log"
: > "${src_log}"
if (
	export MOCK_CMD_LOG="${src_log}"
	export PATH="${mock_bin}:${PATH}"
	orig_ifs="${IFS}"
	unset GITHUB_OUTPUT GITHUB_STEP_SUMMARY
	# shellcheck source=/dev/null
	source "${script_path}" || exit 1
	# shellcheck source=/dev/null
	source "${script_path}" || exit 1
	[[ ${IFS} == "${orig_ifs}" ]] || exit 1
	[[ ! -s ${src_log} ]] || exit 1
	# shellcheck disable=SC2034
	runner_arch="ARM64"
	# shellcheck disable=SC2034
	guess_the_arch="armhf"
	skip_qemu="preset"
	qemu_target=""
	check_qemu_arch > /dev/null || exit 1
	[[ -z ${skip_qemu} && ${qemu_target} == "armhf" ]]
); then
	_pass "Sourcing action.bash twice is idempotent and exposes check_qemu_arch"
else
	_fail "Sourcing action.bash twice is idempotent and exposes check_qemu_arch" "subshell failed"
fi

total=$((pass_count + fail_count))
printf '\nTotal:  %d\n' "${total}"
printf 'Passed: %d\n' "${pass_count}"
printf 'Failed: %d\n' "${fail_count}"

if ((fail_count == 0)); then
	exit 0
fi
exit 1
