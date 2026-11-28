#!/usr/bin/env bash
# Builds GhosttyKit.xcframework (libghostty) from pristine upstream Ghostty (MIT).
# Output: vendor/GhosttyKit.xcframework and vendor/ghostty-share (terminfo, shell integration).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

GHOSTTY_REV=6d244209978e599277904ff3ced7b8a2ebcc528d
ZIG_VERSION=0.17.1
ZIG_SHA=75f1bc7a1e9852f17ec9a0c1895f767c4ec56d46bc8a834920eece1d0359dd8d  # aarch64-macos

mkdir -p .tools .build vendor
zig_dir="$root/.tools/zig-aarch64-macos-$ZIG_VERSION"
if [[ ! -x "$zig_dir/zig" ]]; then
  archive="$root/.tools/zig-$ZIG_VERSION.tar.xz"
  curl --fail --location "https://ziglang.org/download/$ZIG_VERSION/zig-aarch64-macos-$ZIG_VERSION.tar.xz" -o "$archive"
  echo "$ZIG_SHA  $archive" | shasum -a 256 -c -
  tar -xJf "$archive" -C "$root/.tools"
fi

src="$root/.build/ghostty"
if [[ ! -d "$src/.git" ]]; then
  git init -q "$src"
  git -C "$src" remote add origin https://github.com/ghostty-org/ghostty.git
fi
# Anser's patches stack (later ones build on earlier ones), so they're applied together onto
# pristine upstream, and a stamp records which set is in the tree. Rebuilding with the same
# patches skips this step; changed patches (or a new GHOSTTY_REV) start again from pristine.
# Edits made in the tree but not yet saved to patches/ are never thrown away silently.
stamp="$src/.git/anser-patches"
want="$( { echo "$GHOSTTY_REV"; cat "$root"/patches/*.patch; } | shasum -a 256 | cut -c1-64)"
tree_hash() { git -C "$src" diff | shasum -a 256 | cut -c1-64; }
have="" have_tree=""
[[ -f "$stamp" ]] && read -r have have_tree < "$stamp"
if [[ "$have" != "$want" ]]; then
  # Edits in the tree that no stamp accounts for (made by hand, or by an older version of
  # this script) are kept unless applying the patches gives exactly the same tree.
  edits="$(mktemp)"; trap 'rm -f "$edits"' EXIT
  git -C "$src" diff > "$edits"
  unsaved=0
  [[ -s "$edits" && "$(tree_hash)" != "$have_tree" && "${GHOSTTY_DISCARD_EDITS:-}" != 1 ]] && unsaved=1
  if [[ "$(git -C "$src" rev-parse HEAD 2>/dev/null)" != "$GHOSTTY_REV" ]]; then
    if (( unsaved )); then
      echo "$src has edits that aren't in patches/; rerun with GHOSTTY_DISCARD_EDITS=1 to drop them." >&2; exit 1
    fi
    git -C "$src" checkout -q -- .
    git -C "$src" fetch --depth 1 origin "$GHOSTTY_REV"
    git -C "$src" checkout -q --detach FETCH_HEAD
  fi
  git -C "$src" checkout -q -- .
  rm -f "$stamp"
  for p in "$root"/patches/*.patch; do
    if ! git -C "$src" apply "$p"; then
      echo "Patch does not apply: $p" >&2
      (( unsaved )) && { git -C "$src" checkout -q -- .; git -C "$src" apply "$edits"; echo "(your edits in $src were put back)" >&2; }
      exit 1
    fi
  done
  if (( unsaved )) && ! git -C "$src" diff | cmp -s - "$edits"; then
    git -C "$src" checkout -q -- .
    git -C "$src" apply "$edits"
    echo "$src has edits that aren't in patches/ (left as they were)." >&2
    echo "Save them into the patch first, or rerun with GHOSTTY_DISCARD_EDITS=1 to drop them." >&2
    exit 1
  fi
  echo "$want $(tree_hash)" > "$stamp"
fi

(cd "$src" && "$zig_dir/zig" build -Doptimize=ReleaseFast -Demit-xcframework=true \
  -Demit-macos-app=false -Dxcframework-target=native -Dsentry=false)

rm -rf vendor/GhosttyKit.xcframework vendor/ghostty-share
cp -R "$src/macos/GhosttyKit.xcframework" vendor/
mkdir -p vendor/ghostty-share
cp -R "$src/zig-out/share/ghostty" "$src/zig-out/share/terminfo" vendor/ghostty-share/
cp "$src/LICENSE" vendor/ghostty-share/GHOSTTY-LICENSE
echo "libghostty ready in vendor/"
