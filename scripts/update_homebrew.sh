#!/bin/bash
#
# Points the Homebrew cask at a published release: sets the version and checksum in Casks/tarn.rb
# of github.com/Rishab87/homebrew-tap and pushes. scripts/publish.sh runs it last.
# People install with: brew install --cask rishab87/tap/tarn
#
#   scripts/update_homebrew.sh <version> <build> <Tarn.dmg>
#   DRY_RUN=1 scripts/update_homebrew.sh ...     show the change, push nothing
set -euo pipefail

[[ $# -eq 3 ]] || { echo "usage: $0 <version> <build> <Tarn.dmg>" >&2; exit 2; }
VERSION=$1; BUILD=$2; DMG=$3
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAP="https://github.com/Rishab87/homebrew-tap.git"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

[[ -f $DMG ]] || die "no such file: $DMG"
SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
git clone -q --depth 1 "$TAP" "$WORK/tap"
CASK="$WORK/tap/Casks/tarn.rb"
sed -i '' -E "s/^  version \".*\"/  version \"$VERSION,$BUILD\"/; s/^  sha256 \".*\"/  sha256 \"$SHA\"/" "$CASK"
grep -q "^  version \"$VERSION,$BUILD\"" "$CASK" && grep -q "^  sha256 \"$SHA\"" "$CASK" || die "could not rewrite Casks/tarn.rb"

cd "$WORK/tap"
if git diff --quiet; then echo "Homebrew cask is already at $VERSION ($BUILD)"; exit 0; fi
git --no-pager diff --unified=0 | grep '^[+-]  '
if [[ ${DRY_RUN:-} == 1 ]]; then echo "dry run: nothing pushed"; exit 0; fi
git -c user.name="$(git -C "$ROOT" config user.name)" -c user.email="$(git -C "$ROOT" config user.email)" \
  commit -q -am "Tarn $VERSION"
git push -q origin HEAD
echo "Homebrew cask updated to $VERSION ($BUILD)"
