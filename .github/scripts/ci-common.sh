#!/usr/bin/env bash

CI_SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CI_REPO_ROOT="${REPO_ROOT:-$(cd -- "$CI_SCRIPT_DIR/../.." && pwd)}"

ci_write_output() {
	local name="$1"
	local value="$2"

	[[ -n "${GITHUB_OUTPUT:-}" ]] || return 0
	printf '%s=%s\n' "$name" "$value" >> "$GITHUB_OUTPUT"
}

ci_require_commit_sha() {
	local sha="$1"

	[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || {
		printf '无效的 Git 提交 SHA：%s\n' "$sha" >&2
		return 1
	}
}

ci_discover_packages() {
	find "$CI_REPO_ROOT" -mindepth 2 -maxdepth 2 -type f -name Makefile \
		-printf '%h\n' |
		sed "s#^$CI_REPO_ROOT/##" |
		awk -F / '$1 !~ /^\./' |
		sort -u
}

ci_make_value() {
	local package_dir="$1"
	local variable="$2"
	local makefile="$CI_REPO_ROOT/$package_dir/Makefile"
	local value

	value="$(sed -n "s/^${variable}:=//p" "$makefile" | head -n1)"
	if [[ "$variable" == PKG_VERSION && "$value" == *"\$("* ]]; then
		{
			awk '/^PKG_(NAME|UPSTREAM_VERSION|VERSION|RELEASE):=/' "$makefile"
			printf "\nci-print-version:\n\t@printf '%%s\\\\n' '\$(PKG_VERSION)'\n"
		} | make --no-print-directory -rRs -f - ci-print-version
	else
		printf '%s\n' "$value"
	fi
}

ci_package_name() {
	local package_dir="$1"
	local name

	name="$(ci_make_value "$package_dir" PKG_NAME)"
	if [[ -z "$name" ]]; then
		name="$(ci_make_value "$package_dir" LUCI_NAME)"
	fi
	if [[ -z "$name" ]]; then
		name="$(basename "$package_dir")"
	fi
	printf '%s\n' "$name"
}

ci_package_names() {
	local package_dir="$1"
	local manifest="$CI_REPO_ROOT/$package_dir/APK-PACKAGES"
	local name
	local -a names=()
	local -A seen=()

	if [[ ! -f "$manifest" ]]; then
		ci_package_name "$package_dir"
		return
	fi

	while IFS= read -r name || [[ -n "$name" ]]; do
		[[ -n "$name" ]] || continue
		[[ "$name" == \#* ]] && continue
		[[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9.+-]*$ ]] || {
			printf 'Invalid package name in %s: %s\n' "$manifest" "$name" >&2
			return 1
		}
		[[ -z "${seen[$name]:-}" ]] || {
			printf 'Duplicate package name in %s: %s\n' "$manifest" "$name" >&2
			return 1
		}
		seen["$name"]=1
		names+=("$name")
	done < "$manifest"

	(( ${#seen[@]} > 0 )) || {
		printf 'No package names in %s\n' "$manifest" >&2
		return 1
	}
	printf '%s\n' "${names[@]}"
}

ci_join_csv() {
	local IFS=,
	printf '%s\n' "$*"
}

ci_format_csv() {
	awk -v value="$1" 'BEGIN {
		n = split(value, fields, /,[[:space:]]*/)
		for (i = 1; i <= n; i++) {
			if (fields[i] == "") continue
			printf "%s%s", count++ ? ", " : "", fields[i]
		}
		print ""
	}'
}
