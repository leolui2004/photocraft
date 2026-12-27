#!/usr/bin/env bash
# Build the Windows x64 portable zip on Linux, with the MSVC target through cargo-xwin.
#
#   sudo apt install -y clang-20 lld-20 llvm-20 zip git
#   packaging/windows/portable-from-linux.sh
#
# The Microsoft C++ headers need Clang 19 or newer; the newest /usr/lib/llvm-* is used, or LLVM_BIN.
#
# Writes $DIST/photocraft-gemini-windows-x64-portable.zip (default: dist/release). The contents and
# checks follow package.ps1; the MSI and code signing need Windows.
#
# cargo-xwin downloads the Microsoft CRT and Windows SDK, under the license at
# https://go.microsoft.com/fwlink/?LinkId=2086102. The translations (craft-i18n.rev) and fonts (the
# ref in release.yml) are checked out into target/windows-portable unless CRAFT_I18N_DIR and
# CRAFT_FONTS_DIR name checkouts.
set -euo pipefail
. "$(dirname "$0")/../env.sh"
cd "$ROOT"

if [[ -d "$ROOT/.toolchain/cargo" ]]; then
  export RUSTUP_HOME="$ROOT/.toolchain/rustup" CARGO_HOME="$ROOT/.toolchain/cargo"
  PATH="$CARGO_HOME/bin:$PATH"
fi
LLVM="$(find /usr/lib -maxdepth 1 -name 'llvm-*' 2>/dev/null | sort -V | tail -1)"
export PATH="${LLVM_BIN:-$LLVM/bin}:$PATH"
for tool in cargo git zip clang lld-link llvm-lib llvm-rc; do
  command -v "$tool" >/dev/null || { echo "error: $tool not found; run: sudo apt install -y clang-20 lld-20 llvm-20 zip git" >&2; exit 1; }
done
CLANG="$(clang -dumpversion)"
((${CLANG%%.*} >= 19)) || { echo "error: Clang $CLANG is too old for the Microsoft C++ headers; run: sudo apt install -y clang-20 lld-20 llvm-20" >&2; exit 1; }

TARGET=x86_64-pc-windows-msvc
NAME=photocraft-gemini-windows-x64-portable
WORK="$CARGO_TARGET_DIR/windows-portable"
BIN="$CARGO_TARGET_DIR/$TARGET/release"
mkdir -p "$WORK"

checkout() {
  local repo="$1" rev="$2" dir="$WORK/$1"
  [[ -n "$rev" ]] || { echo "error: no pinned commit for $repo" >&2; exit 1; }
  if [[ ! -d "$dir/.git" ]]; then git clone -q "https://github.com/storytold/$repo" "$dir"; fi
  git -C "$dir" cat-file -e "$rev^{commit}" 2>/dev/null || git -C "$dir" fetch -q origin
  git -C "$dir" checkout -q "$rev"
  echo "$dir"
}
if [[ -z "${CRAFT_I18N_DIR:-}" ]]; then CRAFT_I18N_DIR="$(checkout craft-i18n "$(tr -d '[:space:]' <craft-i18n.rev)")"; fi
if [[ -z "${CRAFT_FONTS_DIR:-}" ]]; then CRAFT_FONTS_DIR="$(checkout craft-fonts "$(awk '$1 == "craft-fonts-ref:" { print $2 }' .github/workflows/release.yml)")"; fi
export CRAFT_I18N_DIR CRAFT_FONTS_DIR CRAFT_I18N_REQUIRED=1 PHOTOCRAFT_REQUIRE_WINRES=1
export CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_RUSTFLAGS="-C target-feature=+crt-static"

rustup target add "$TARGET"
command -v cargo-xwin >/dev/null || cargo install cargo-xwin --locked

echo "==> PhotoCraft $VERSION for Windows x64"
cargo xwin build --release --locked -p photocraft -p photocraft-cli --features heif --target "$TARGET"
cargo xwin build --release --locked -p photocraft-gemini-retouch --target "$TARGET"

# PE machine 0x8664 (x64) and subsystem: 2 = GUI, 3 = console.
check_pe() {
  local file="$1" subsystem="$2" pe got
  pe="$(od -An -tu4 -j60 -N4 "$file" | tr -d ' ')"
  got="$(od -An -tx2 -j$((pe + 4)) -N2 "$file" | tr -d ' ') $(od -An -tu2 -j$((pe + 92)) -N2 "$file" | tr -d ' ')"
  [[ "$got" == "8664 $subsystem" ]] || { echo "error: $file has PE machine and subsystem '$got', expected '8664 $subsystem'" >&2; exit 1; }
  echo "ok $(basename "$file"): x64, PE subsystem $subsystem"
}
check_pe "$BIN/photocraft.exe" 2
check_pe "$BIN/photocraft-cli.exe" 3
check_pe "$BIN/photocraft-gemini-retouch.exe" 3

STAGE="$(mktemp -d "$WORK/stage.XXXXXX")"
chmod 755 "$STAGE"
cp "$BIN/photocraft.exe" "$BIN/photocraft-cli.exe" "$BIN/photocraft-gemini-retouch.exe" "$ROOT/packaging/windows/portable.txt" "$STAGE/"
copy_docs "$STAGE"
rm -f "$DIST/$NAME.zip"
# The files sit at the top of the archive, as in package.ps1.
(cd "$STAGE" && zip -qr -9 "$DIST/$NAME.zip" .)
ls -l "$DIST/$NAME.zip"
sha256sum "$DIST/$NAME.zip"
