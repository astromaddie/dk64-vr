#!/usr/bin/env bash
# Applies the small RecompFrontend and N64ModernRuntime patches from
# third_party/rom-dependencies to the pinned public submodule commits. Every build path runs it:
# tools/vr/prepare-public-dependencies.sh, tools/docker/build-linux.sh and CMake's configure
# step. Running it again is a no-op. It refuses a checkout with other local changes.
#
# Inside the build container the submodules' git directories aren't mounted, so there it falls
# back to patch(1) and only checks that each patch is either fully applied or applies cleanly.
set -euo pipefail

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
patches="$repo/third_party/rom-dependencies"

# dependency dir | patch file | patch SHA-256 | pinned public base
deps=(
	"lib/RecompFrontend|recompfrontend-rom-selection.patch|5d36197792af6b4f8e906c3590e68c6f03baa42e21e6bc96d3fe0cceca5eef8a|57939cca97ba5892726c1787f5c048bcb5155324"
	"lib/N64ModernRuntime|n64modernruntime-stored-rom-policy.patch|57b84ce5aa100bcc77267f8538d49dc5b0479e3fff9122600f8066cf593b91f8|8fe786b52177d087821cf3affb85296f663b508d"
)

sha256() {
	if command -v sha256sum > /dev/null; then sha256sum "$1" | awk '{print $1}'; else shasum -a 256 "$1" | awk '{print $1}'; fi
}

prepare() {
	local dir="$repo/$1" patch="$patches/$2" want="$3" base="$4" name="$1"
	[[ "$(sha256 "$patch")" == "$want" ]] || { echo "unexpected SHA-256 for $patch" >&2; exit 1; }
	[[ -f "$dir/CMakeLists.txt" ]] || { echo "$name is not checked out (git submodule update --init --recursive)" >&2; exit 1; }

	if git -C "$dir" rev-parse HEAD > /dev/null 2>&1; then
		local head
		head="$(git -C "$dir" rev-parse HEAD)"
		[[ "$head" == "$base" ]] || {
			echo "$name is at $head, the ROM patch is for $base; refresh $2 for the new commit" >&2
			exit 1
		}
		local dirty patched
		dirty="$(git -C "$dir" status --porcelain --untracked-files=all | awk '{print $2}' | LC_ALL=C sort)"
		patched="$(git -C "$dir" apply --numstat "$patch" | awk '{print $3}' | LC_ALL=C sort)"
		if git -C "$dir" apply --reverse --check "$patch" > /dev/null 2>&1 && [[ "$dirty" == "$patched" ]]; then
			echo "$name: ROM patch already applied"
			return
		fi
		if [[ -n "$dirty" ]]; then
			echo "refusing to patch $name: it has other local changes" >&2
			printf '  %s\n' $dirty >&2
			exit 1
		fi
		git -C "$dir" apply --check "$patch"
		git -C "$dir" apply "$patch"
		echo "$name: applied ROM patch"
	else
		if patch -d "$dir" -p1 -R -s -f --dry-run < "$patch" > /dev/null 2>&1; then
			echo "$name: ROM patch already applied"
			return
		fi
		patch -d "$dir" -p1 -s -f --dry-run < "$patch" > /dev/null || {
			echo "refusing to patch $name: $2 neither applies cleanly nor is already applied" >&2
			exit 1
		}
		patch -d "$dir" -p1 -s -f < "$patch"
		echo "$name: applied ROM patch"
	fi
}

for dep in "${deps[@]}"; do
	IFS='|' read -r dir file hash base <<< "$dep"
	prepare "$dir" "$file" "$hash" "$base"
done
