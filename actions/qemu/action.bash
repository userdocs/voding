#!/bin/bash
#
# QEMU User Static Installer Action Script
#
# Standalone, sourceable Bash implementation of [OWNER]/actions (qemu/action.yml):
# - Skips QEMU installation when target architecture runs natively on the host
# - Emits skip_qemu / qemu_target via GITHUB_OUTPUT and GITHUB_STEP_SUMMARY
# - Installs libpipeline1, qemu-user-binfmt, and binfmt-support when emulation is needed
# - Registers 32-bit ARM binfmt_misc (qemu-arm.conf) on ARM64 runners for armel/armhf/armv7

# Runner and target architecture inputs (kept mutable when sourced for unit testing)
# shellcheck disable=SC2153
runner_arch="${runner_arch:-${RUNNER_ARCH:-}}"
guess_the_arch="${guess_the_arch:-${inputs_target_arch:-}}"

# Binfmt filesystem paths (env-overridable for offline rootless unit tests)
binfmt_proc_arm="${QEMU_BINFMT_PROC_ARM:-/proc/sys/fs/binfmt_misc/qemu-arm}"
binfmt_usr_conf="${QEMU_BINFMT_USR_CONF:-/usr/share/qemu/binfmt.d/qemu-arm.conf}"
binfmt_etc_dir="${QEMU_BINFMT_ETC_DIR:-/etc/binfmt.d}"

declare skip_qemu=""
declare qemu_target=""

log_info() {
	printf '[INFO] %s\n' "$1"
}

log_error() {
	printf '[ERROR] %s\n' "$1" >&2
}

log_debug() {
	printf '[DEBUG] %s\n' "$1"
}

# Validate a GitHub Actions file-command path (reject symlinks, non-regular files, and unwritable targets)
validate_gh_file_target() {
	local file_path="$1"
	local label="$2"
	local parent_dir

	[[ -z ${file_path} ]] && return 0

	if [[ -L ${file_path} ]]; then
		log_error "Security: ${label} must not be a symbolic link"
		return 1
	fi
	if [[ -e ${file_path} && ! -f ${file_path} && ${file_path} != "/dev/null" ]]; then
		log_error "Security: ${label} must be a regular file: ${file_path}"
		return 1
	fi
	if [[ ${file_path} == */* ]]; then
		parent_dir="${file_path%/*}"
		[[ -z ${parent_dir} ]] && parent_dir="/"
	else
		parent_dir="."
	fi
	if [[ ! -d ${parent_dir} ]]; then
		log_error "Failed to access parent directory for ${label}: ${parent_dir}"
		return 1
	fi
	if [[ -e ${file_path} ]]; then
		if [[ ! -w ${file_path} ]]; then
			log_error "Failed to write to ${label} (not writable): ${file_path}"
			return 1
		fi
	elif [[ ! -w ${parent_dir} ]]; then
		log_error "Failed to write to ${label} (directory not writable): ${parent_dir}"
		return 1
	fi
	return 0
}

validate_inputs() {
	local LC_ALL=C

	if [[ ${runner_arch} == *$'\n'* || ${runner_arch} == *$'\r'* ]]; then
		log_error "Security: runner_arch must not contain newline characters"
		return 1
	fi
	if [[ ${guess_the_arch} == *$'\n'* || ${guess_the_arch} == *$'\r'* ]]; then
		log_error "Security: target_arch must not contain newline characters"
		return 1
	fi
	validate_gh_file_target "${GITHUB_OUTPUT:-}" "GITHUB_OUTPUT" || return 1
	validate_gh_file_target "${GITHUB_STEP_SUMMARY:-}" "GITHUB_STEP_SUMMARY" || return 1
	return 0
}

to_gh_output() {
	local LC_ALL=C
	local kv="$1"

	if [[ ${kv} == *$'\n'* || ${kv} == *$'\r'* || ! ${kv} =~ ^[A-Za-z_][A-Za-z0-9_]*=.*$ ]]; then
		log_error "Security: Invalid key=value entry for GITHUB_OUTPUT"
		return 1
	fi
	if [[ -n ${GITHUB_OUTPUT:-} ]]; then
		validate_gh_file_target "${GITHUB_OUTPUT}" "GITHUB_OUTPUT" || return 1
		printf '%s\n' "${kv}" >> "${GITHUB_OUTPUT}" || {
			log_error "Failed to write to GITHUB_OUTPUT"
			return 1
		}
	fi
	printf '%s\n' "${kv}"
}

log_summary() {
	local line="$1"
	local fence='```'

	if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
		validate_gh_file_target "${GITHUB_STEP_SUMMARY}" "GITHUB_STEP_SUMMARY" || return 1
		{
			printf '%sbash\n' "${fence}" \
				&& printf '%s\n' "${line}" \
				&& printf '%s\n' "${fence}"
		} >> "${GITHUB_STEP_SUMMARY}" || {
			log_error "Failed to write to GITHUB_STEP_SUMMARY"
			return 1
		}
	fi
	printf '%sbash\n' "${fence}"
	printf '%s\n' "${line}"
	printf '%s\n' "${fence}"
}

check_qemu_arch() {
	local LC_ALL=C

	skip_qemu=""
	qemu_target=""

	case "${runner_arch}" in
		X86 | X64)
			if [[ ${guess_the_arch} =~ ^((default|amd64|x86|i386|i586|i686).*)$ ]]; then
				skip_qemu="true"
				to_gh_output "skip_qemu=true" || return 1
				log_summary "skip_qemu=true" || return 1
			fi
			;;
		ARM | ARM64)
			# arm64 hosts cannot run 32-bit arm binaries natively so those targets still need qemu
			if [[ ${guess_the_arch} =~ ^((default|aarch64|arm).*)$ ]] \
				&& ! [[ ${runner_arch} == "ARM64" && ${guess_the_arch} =~ ^(armel|armhf|armv7)$ ]]; then
				skip_qemu="true"
				to_gh_output "skip_qemu=true" || return 1
				log_summary "skip_qemu=true" || return 1
			fi
			;;
	esac

	if [[ -z ${skip_qemu} ]]; then
		qemu_target="${guess_the_arch}"
		log_summary "host_arch=${runner_arch}" || return 1
		log_summary "qemu_target=${qemu_target}" || return 1
		to_gh_output "qemu_target=${qemu_target}" || return 1
	fi
	return 0
}

install_qemu_packages() {
	sudo apt-get update || {
		log_error "Failed to update apt package cache"
		return 1
	}
	sudo apt-get install -y libpipeline1 qemu-user-binfmt binfmt-support || {
		log_error "Failed to install QEMU user-mode binfmt packages"
		return 1
	}
	return 0
}

# Ubuntu's arm64 qemu-user-binfmt omits qemu-arm.conf, breaking 32-bit ARM on AArch64-only CPUs (e.g. Cobalt 100)
register_arm32_binfmt() {
	local LC_ALL=C

	if [[ ${qemu_target} =~ ^(armel|armhf|armv7)$ ]]; then
		if [[ ! -e ${binfmt_proc_arm} && -f ${binfmt_usr_conf} ]]; then
			sudo mkdir -p "${binfmt_etc_dir}" || {
				log_error "Failed to create binfmt configuration directory: ${binfmt_etc_dir}"
				return 1
			}
			sudo ln -sfn "${binfmt_usr_conf}" "${binfmt_etc_dir}/qemu-arm.conf" || {
				log_error "Failed to link ${binfmt_usr_conf} into ${binfmt_etc_dir}/qemu-arm.conf"
				return 1
			}
			sudo systemctl restart systemd-binfmt || {
				log_error "Failed to restart systemd-binfmt"
				return 1
			}
		fi
		if [[ ! -e ${binfmt_proc_arm} ]]; then
			log_error "${binfmt_proc_arm} is not registered"
			return 1
		fi
	fi
	return 0
}

main() {
	validate_inputs || return 1
	check_qemu_arch || return 1

	if [[ ${skip_qemu} != "true" ]]; then
		install_qemu_packages || return 1
		if [[ ${runner_arch} == "ARM64" ]]; then
			register_arm32_binfmt || return 1
		fi
	fi
	return 0
}

if [[ ${BASH_SOURCE[0]} == "${0}" ]]; then
	main "$@" || exit 1
fi
