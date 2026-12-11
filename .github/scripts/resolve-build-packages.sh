#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=ci-common.sh
source "$SCRIPT_DIR/ci-common.sh"

REQUESTED_PACKAGES="${1:-}"
SOURCE_SHA="${2:-${SOURCE_SHA:-${GITHUB_SHA:-}}}"

ci_require_commit_sha "$SOURCE_SHA"
git -C "$CI_REPO_ROOT" cat-file -e "$SOURCE_SHA^{commit}"

temp_dir="$(mktemp -d)"
trap 'rm -rf -- "$temp_dir"' EXIT
ci_discover_packages > "$temp_dir/packages"
mapfile -t all_packages < "$temp_dir/packages"
selected_packages=()

REQUESTED_TRIMMED="${REQUESTED_PACKAGES//[[:space:]]/}"
if [[ -z "$REQUESTED_TRIMMED" ]]; then
	printf '请填写需要编译的软件包目录名（逗号分隔，或填 all 编译全部）。\n' >&2
	exit 2
fi

if [[ "$REQUESTED_TRIMMED" == "all" ]]; then
	selected_packages=("${all_packages[@]}")
else
	IFS=',' read -ra requested <<< "$REQUESTED_PACKAGES"
	for package in "${requested[@]}"; do
		package="${package//[[:space:]]/}"
		package="${package%/}"
		[[ -n "$package" ]] || continue
		if ! printf '%s\n' "${all_packages[@]}" | grep -Fqx "$package"; then
			printf '未知软件包目录：%s\n' "$package" >&2
			exit 1
		fi
		selected_packages+=("$package")
	done
fi

(( ${#selected_packages[@]} > 0 )) || {
	printf '未匹配到任何有效软件包。\n' >&2
	exit 1
}

printf '%s\n' "${selected_packages[@]}" | awk 'NF && !seen[$0]++' | sort > "$temp_dir/selected-packages"
mapfile -t selected_packages < "$temp_dir/selected-packages"
packages_csv="$(ci_join_csv "${selected_packages[@]}")"
packages_display="$(ci_format_csv "$packages_csv")"

ci_write_output source_sha "$SOURCE_SHA"
ci_write_output packages "$packages_csv"
ci_write_output packages_display "$packages_display"

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
	printf '### 待编译 APK 软件包：%s\n' "$packages_display" >> "$GITHUB_STEP_SUMMARY"
fi
