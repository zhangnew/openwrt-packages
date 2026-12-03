#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"
MANIFEST_FILE="$REPO_ROOT/.github/packages.tsv"
STATE_FILE="$REPO_ROOT/.github/sync-state.tsv"
PATCH_DIR="$REPO_ROOT/.github/diy/patches"

PACKAGE_BRANCH="${PACKAGE_BRANCH:-main}"
FORCE_SYNC="${FORCE_SYNC:-false}"
SOURCE_FILTER="${SOURCE_FILTER:-}"
DRY_RUN="${DRY_RUN:-false}"

cd "$REPO_ROOT"

[[ -f "$MANIFEST_FILE" ]] || {
	printf '缺少包清单：%s\n' "$MANIFEST_FILE" >&2
	exit 1
}
[[ -f "$STATE_FILE" ]] || : > "$STATE_FILE"

TEMP_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT INT TERM

declare -A SYNC_STATE=()
while IFS=$'\t' read -r sid sha; do
	[[ -n "${sid:-}" && "$sid" != \#* ]] || continue
	SYNC_STATE["$sid"]="$sha"
done < "$STATE_FILE"

save_state_file() {
	local tmp_state="$TEMP_ROOT/sync-state.tsv"
	: > "$tmp_state"
	for sid in "${!SYNC_STATE[@]}"; do
		printf '%s\t%s\n' "$sid" "${SYNC_STATE[$sid]}" >> "$tmp_state"
	done
	LC_ALL=C sort -t $'\t' -k1,1 "$tmp_state" > "$STATE_FILE"
}

resolve_upstream_sha() {
	local repo_url="$1"
	local branch="$2"
	local ref_query

	if [[ "$branch" == HEAD ]]; then
		ref_query="HEAD"
	else
		ref_query="refs/heads/$branch"
	fi
	git ls-remote --exit-code "$repo_url" "$ref_query" | awk 'NR==1 {print $1}'
}

normalize_staged_packages() {
	local stage_dir="$1"
	local pkg_dir makefile pkg_name

	# 清理上游仓库元数据与无用脚本
	find "$stage_dir" -mindepth 2 -maxdepth 2 \
		\( -name .git -o -name .gitattributes -o -name .svn -o -name .github -o -name .gitignore \) \
		-exec rm -rf {} +
	find "$stage_dir" -type f -name 'update.sh' -delete

	for pkg_dir in "$stage_dir"/*; do
		[[ -d "$pkg_dir" ]] || continue
		pkg_name="${pkg_dir##*/}"
		makefile="$pkg_dir/Makefile"

		if [[ -f "$makefile" ]]; then
			sed -i \
				-e 's?include \.\./\.\./\(lang\|devel\)?include $(TOPDIR)/feeds/packages/\1?' \
				-e 's?2. Clash For OpenWRT?3. Applications?' \
				-e 's?\.\./\.\./luci.mk?$(TOPDIR)/feeds/luci/luci.mk?' \
				-e 's/ca-certificates/ca-bundle/' \
				-e 's/php7/php8/g' \
				-e 's/+docker /+docker +dockerd /g' \
				"$makefile"

			case "$pkg_name" in
				luci-app-openclash)
					sed -i 's/+libcap /+libcap +libcap-bin /' "$makefile"
					;;
				luci-theme-alpha)
					sed -i 's/-beta//g' "$makefile"
					;;
				luci-app-argon-config)
					sed -i 's/\(+luci-compat\)/\1 +luci-theme-argon/' "$makefile"
					;;
				luci-app-design-config)
					sed -i 's/\(+luci-compat\)/\1 +luci-theme-design/' "$makefile"
					;;
				luci-app-argone-config)
					sed -i 's/\(+luci-compat\)/\1 +luci-theme-argone/' "$makefile"
					;;
				luci-theme-design)
					if [[ -f "$PATCH_DIR/luci-theme-design.patch" ]] &&
						patch -d "$stage_dir" -p1 --dry-run -s < "$PATCH_DIR/luci-theme-design.patch" >/dev/null 2>&1; then
						patch -d "$stage_dir" -p1 < "$PATCH_DIR/luci-theme-design.patch"
					fi
					;;
			esac
		fi

		# 翻译目录 zh-cn <-> zh_Hans 软链兼容
		if [[ -d "$pkg_dir/po" ]]; then
			if [[ -d "$pkg_dir/po/zh-cn" && ! -e "$pkg_dir/po/zh_Hans" ]]; then
				ln -s zh-cn "$pkg_dir/po/zh_Hans"
			elif [[ -d "$pkg_dir/po/zh_Hans" && ! -e "$pkg_dir/po/zh-cn" ]]; then
				ln -s zh_Hans "$pkg_dir/po/zh-cn"
			fi
		fi

		# 为缺少 ACL 的 LuCI 应用自动生成基础 UCI ACL
		if [[ "$pkg_name" == luci-app-* ]] &&
			! compgen -G "$pkg_dir/root/usr/share/rpcd/acl.d/*.json" >/dev/null; then
			local -a configs=("$pkg_dir"/root/etc/config/*)
			if (( ${#configs[@]} == 1 )) && [[ -f "${configs[0]}" ]]; then
				local conf_name="${configs[0]##*/}"
				mkdir -p "$pkg_dir/root/usr/share/rpcd/acl.d"
				cat > "$pkg_dir/root/usr/share/rpcd/acl.d/${pkg_name}.json" <<EOF
{
	"${pkg_name}": {
		"description": "Grant UCI access for ${pkg_name}",
		"read": {
			"uci": [ "${conf_name}" ]
		},
		"write": {
			"uci": [ "${conf_name}" ]
		}
	}
}
EOF
			fi
		fi
	done
}

sync_one_source() {
	local source_id="$1"
	local repo_url="$2"
	local branch="$3"
	local mode="$4"
	local mappings="$5"

	local -a src_paths=()
	local -a dest_names=()
	local IFS_OLD="$IFS"
	IFS=',' read -ra map_items <<< "$mappings"
	IFS="$IFS_OLD"

	local item src_p dst_n
	for item in "${map_items[@]}"; do
		if [[ "$item" == *:* ]]; then
			src_p="${item%%:*}"
			dst_n="${item##*:}"
		else
			src_p="$item"
			dst_n="${item##*/}"
		fi
		src_paths+=("$src_p")
		dest_names+=("$dst_n")
	done

	local upstream_sha
	if ! upstream_sha="$(resolve_upstream_sha "$repo_url" "$branch")"; then
		printf 'ERROR: 无法解析上游 %s (%s)\n' "$source_id" "$repo_url" >&2
		return 1
	fi

	local all_exist=true
	for dst_n in "${dest_names[@]}"; do
		if [[ ! -d "$REPO_ROOT/$dst_n" ]]; then
			all_exist=false
			break
		fi
	done

	if [[ "$FORCE_SYNC" != true && "$all_exist" == true && "${SYNC_STATE[$source_id]:-}" == "$upstream_sha" ]]; then
		printf '[SKIP] %s: 上游无更新 (%s)\n' "$source_id" "${upstream_sha:0:7}"
		return 10
	fi

	local work_dir="$TEMP_ROOT/$source_id"
	local clone_dir="$work_dir/repo"
	local stage_dir="$work_dir/stage"
	rm -rf "$work_dir"
	mkdir -p "$stage_dir"

	local -a branch_args=()
	[[ "$branch" == HEAD ]] || branch_args=(-b "$branch")

	if [[ "$mode" == root ]]; then
		git clone --depth 1 "${branch_args[@]}" "$repo_url" "$clone_dir"
		mv "$clone_dir" "$stage_dir/${dest_names[0]}"
	elif [[ "$mode" == sparse ]]; then
		git clone --depth 1 --filter=blob:none --sparse "${branch_args[@]}" "$repo_url" "$clone_dir"
		git -C "$clone_dir" sparse-checkout init --cone
		git -C "$clone_dir" sparse-checkout set "${src_paths[@]}"
		local idx
		for idx in "${!src_paths[@]}"; do
			src_p="${src_paths[$idx]}"
			dst_n="${dest_names[$idx]}"
			if [[ ! -d "$clone_dir/$src_p" ]]; then
				printf 'ERROR: %s 中缺少路径 %s\n' "$source_id" "$src_p" >&2
				return 1
			fi
			mv "$clone_dir/$src_p" "$stage_dir/$dst_n"
		done
	else
		printf 'ERROR: 未知同步模式 %s (%s)\n' "$mode" "$source_id" >&2
		return 1
	fi

	normalize_staged_packages "$stage_dir"

	for dst_n in "${dest_names[@]}"; do
		mkdir -p "$REPO_ROOT/$dst_n"
		rsync -a --delete "$stage_dir/$dst_n/" "$REPO_ROOT/$dst_n/"
	done

	if [[ -z "$(git status --porcelain -- "${dest_names[@]}")" ]]; then
		printf '[NOOP] %s: 上游提交变化 (%s) 但目标包内容未变\n' "$source_id" "${upstream_sha:0:7}"
		return 10
	fi

	SYNC_STATE["$source_id"]="$upstream_sha"
	save_state_file

	if [[ "$DRY_RUN" == true ]]; then
		printf '[DRY-RUN] %s: 检测到变更 (%s)\n' "$source_id" "${upstream_sha:0:7}"
		return 0
	fi

	git add -- "${dest_names[@]}" "$STATE_FILE"
	git diff --cached --check || true
	git commit -m "chore: 更新 ${source_id} (${upstream_sha:0:7})"
	printf '[UPDATED] %s: 已提交 (%s)\n' "$source_id" "${upstream_sha:0:7}"
	return 0
}

updated_sources=()
skipped_count=0
failed_sources=()

while IFS=$'\t' read -r source_id repo_url branch mode mappings; do
	[[ -n "${source_id:-}" && "$source_id" != \#* ]] || continue
	if [[ -n "$SOURCE_FILTER" && "$source_id" != "$SOURCE_FILTER" ]]; then
		continue
	fi

	set +e
	sync_one_source "$source_id" "$repo_url" "$branch" "$mode" "$mappings"
	rc=$?
	set -e

	if (( rc == 0 )); then
		updated_sources+=("$source_id")
	elif (( rc == 10 )); then
		skipped_count=$((skipped_count + 1))
	else
		failed_sources+=("$source_id")
	fi
done < "$MANIFEST_FILE"

if (( ${#updated_sources[@]} > 0 )) && [[ "$DRY_RUN" != true ]]; then
	git push origin "HEAD:$PACKAGE_BRANCH"
fi

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
	{
		printf '### 软件包增量同步结果\n\n'
		printf -- '- 已更新源（%d）：%s\n' "${#updated_sources[@]}" "${updated_sources[*]:-无}"
		printf -- '- 跳过无更新：%d 个\n' "$skipped_count"
		printf -- '- 失败源（%d）：%s\n' "${#failed_sources[@]}" "${failed_sources[*]:-无}"
	} >> "$GITHUB_STEP_SUMMARY"
fi

printf '同步汇总：更新 %d 个，跳过 %d 个，失败 %d 个\n' \
	"${#updated_sources[@]}" "$skipped_count" "${#failed_sources[@]}"

if (( ${#failed_sources[@]} > 0 )); then
	printf '失败的上游源：%s\n' "${failed_sources[*]}" >&2
	exit 1
fi
