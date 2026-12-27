#!/usr/bin/env bash
# Link the AccessKit shared library for this machine, linux-amd64 or
# darwin-arm64, from the static library of the pinned accesskit-c release into
# lib/<os>-<arch>/. The twin of build-accesskit.ps1 and fetch-accesskit.ps1
# (Windows; -Vendor is only there).
# Usage: ./scripts/build-accesskit.sh
# Env: DEST_DIR (optional; default lib/<os>-<arch>)
#      LINKED_CRATES=1 (optional): print which Rust crates are in the library, for
#      LICENSES/. Needs python3.
#      MAX_GLIBC=2.35 (optional, Linux): stop when the library needs a newer glibc.
# Needs: a C compiler (gcc, or the Xcode command line tools), curl, unzip,
# sha256sum or shasum, nm.
#
# No Rust code is compiled here. The archive's own shared library cannot be used
# as it is: CFFI cannot pass a struct by value, so C functions that take pointers
# (shim/accesskit-shim.c, written by the generator) are linked in, and
# cl_stack_accesskit_version, because the C interface has no version of its own.
#
# The archive has no library for linux-arm64: that platform is not supported.
# Its darwin-amd64 library is not used: nothing here was run there.
#
# The pins are those of the two PowerShell scripts: change all together.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="0.24.0"
ZIP_BYTES=71763891
ZIP_SHA256=648da01c966ad94aef91d15b3af3ffb1f988c137368608b441e3ca4e949cc186
URL="https://github.com/AccessKit/accesskit-c/releases/download/$VERSION/accesskit-c-$VERSION.zip"
HEADER_BYTES=108341
HEADER_SHA256=5bb8f709a6548f8e7318d362e633e84579cbbd71a935c0f942f45acf36e25b65

case "$(uname -s)-$(uname -m)" in
  Linux-x86_64)
    pair=linux-amd64 lib=libaccesskit.so static=lib/linux/x86_64/static/libaccesskit.a
    static_bytes=47372488 static_sha256=be0aefc5468e7e7e5a5ba91e2f24ed8f59d85380140c39a430050ac4491e648c ;;
  Darwin-arm64)
    pair=darwin-arm64 lib=libaccesskit.dylib static=lib/macos/arm64/static/libaccesskit.a
    static_bytes=10689160 static_sha256=f73174f8861135003301e1e8547ced0f43103ca4b387cc69dd6e19765afa59fc ;;
  *) echo "AccessKit $VERSION has no library for $(uname -s) $(uname -m) that is used here (Windows: build-accesskit.ps1)" >&2; exit 1 ;;
esac

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
size() { wc -c < "$1" | tr -d '[:space:]'; }
check() { # file name bytes sha256
  if [[ "$(size "$1")" != "$3" || "$(sha256 "$1")" != "$4" ]]; then
    echo "$2 is not the pinned file" >&2
    echo "  expected $3 bytes $4" >&2
    echo "  got      $(size "$1") bytes $(sha256 "$1")" >&2
    return 1
  fi
}

# --- the archive --------------------------------------------------------------
zip="$ROOT/build/download-$VERSION/accesskit-c-$VERSION.zip"
if [[ ! -f "$zip" ]]; then
  mkdir -p "$(dirname "$zip")"
  echo "==> download $URL"
  curl -fsSL --retry 3 -o "$zip.part" "$URL"
  mv "$zip.part" "$zip"
fi
check "$zip" "$URL" "$ZIP_BYTES" "$ZIP_SHA256" || { rm -f "$zip"; echo "The file was deleted; nothing was unpacked." >&2; exit 1; }
echo "==> sha256 ok: $(basename "$zip") ($ZIP_BYTES bytes)"

build="$ROOT/build/link-$VERSION-$pair"
rm -rf "$build"
mkdir -p "$build/archive" "$build/work"
unzip -q "$zip" "accesskit-c-$VERSION/$static" "accesskit-c-$VERSION/include/accesskit.h" \
  "accesskit-c-$VERSION/Cargo.lock" -d "$build/archive"
src="$build/archive/accesskit-c-$VERSION"
check "$src/$static" "$static" "$static_bytes" "$static_sha256"
check "$src/include/accesskit.h" include/accesskit.h "$HEADER_BYTES" "$HEADER_SHA256"
# The binding and the shim are generated from the vendored header.
cmp "$ROOT/vendor/accesskit/include/accesskit.h" "$src/include/accesskit.h"

# --- link ---------------------------------------------------------------------
cd "$build/work"
cat > version.c <<EOF
/* Added by cl-stack-accesskit (MIT): the accesskit-c release this library was linked from. */
const char *cl_stack_accesskit_version(void);
const char *cl_stack_accesskit_version(void) { return "$VERSION"; }
EOF
sources=("$ROOT/shim/accesskit-shim.c" version.c)
flags=(-O2 -fPIC -Wall -Werror -I "$src/include")
if [[ "$pair" == linux-* ]]; then
  cat > exports.map <<'EOF'
{ global: accesskit_*; cl_stack_accesskit_*; local: *; };
EOF
  link() { # file flag...
    "${CC:-cc}" -shared "${flags[@]}" -o "$1" "${sources[@]}" "$src/$static" \
      -Wl,-soname,"$lib" -Wl,--version-script=exports.map -Wl,--gc-sections "${@:2}" \
      -Wl,--no-undefined -Wl,-z,relro -Wl,-z,now -lgcc_s -lpthread -ldl -lm -lrt -lc
  }
  link "$lib" -Wl,-s
else
  printf '_accesskit_*\n_cl_stack_accesskit_*\n' > exports.txt
  # The linker signs an arm64 library itself (ad hoc); nothing may change the
  # file afterwards, so it also strips.
  link() { # file flag...
    "${CC:-cc}" -dynamiclib -mmacosx-version-min=12.0 "${flags[@]}" -o "$1" "${sources[@]}" "$src/$static" \
      -install_name "@rpath/$lib" -Wl,-exported_symbols_list,exports.txt -Wl,-dead_strip "${@:2}" \
      -framework AppKit -framework Foundation -framework CoreFoundation -lobjc -liconv
  }
  link "$lib" -Wl,-S -Wl,-x
fi

# --- check what it exports and imports ----------------------------------------
# The functions of the header for this platform, as the compiler sees them, with
# those of the shim and the version.
functions() { "${CC:-cc}" -E -P -I "$src/include" "$1" | tr '\n' ' ' | grep -oE "\b$2[a-z0-9_]+ *\(" | tr -d ' (' | sort -u; }
{ functions "$src/include/accesskit.h" accesskit_; functions "$ROOT/shim/accesskit-shim.c" cl_stack_accesskit_
  echo cl_stack_accesskit_version; } | LC_ALL=C sort -u > expected.txt
if [[ "$pair" == linux-* ]]; then nm -D --defined-only "$lib" | awk '$2 == "T" {print $3}'
else nm -gU "$lib" | awk '$2 == "T" {print substr($3, 2)}'; fi | LC_ALL=C sort -u > exported.txt
if ! diff expected.txt exported.txt; then
  echo "the exports are not the header's functions and the shim's" >&2
  exit 1
fi
echo "==> exports: $(wc -l < exported.txt | tr -d ' ') functions"

if [[ "$pair" == linux-* ]]; then
  needed="$(readelf -d "$lib" | sed -n 's/.*(NEEDED).*\[\(.*\)\].*/\1/p')"
  allowed='^(lib(c|m|dl|pthread|rt)\.so\.[0-9]+|libgcc_s\.so\.1|ld-linux-x86-64\.so\.2)$'
  glibc="$(objdump -T "$lib" | grep -oE 'GLIBC_[0-9.]+' | sort -uV | tail -1)"
  echo "==> newest glibc symbols: $glibc"
  if [[ -n "${MAX_GLIBC:-}" && "$(printf 'GLIBC_%s\n%s\n' "$MAX_GLIBC" "$glibc" | sort -V | tail -1)" != "GLIBC_$MAX_GLIBC" ]]; then
    echo "$lib needs $glibc, newer than $MAX_GLIBC: link it on an older system" >&2
    exit 1
  fi
else
  needed="$(otool -L "$lib" | tail -n +3 | awk '{print $1}')"
  allowed='^(/System/Library/Frameworks/|/usr/lib/)'
  codesign --verify "$lib"
fi
echo "==> needs: $(tr '\n' ' ' <<<"$needed")"
if grep -vE "$allowed" <<<"$needed"; then
  echo "$lib needs a library a plain system may lack" >&2
  exit 1
fi

# --- the crates in it, on request ---------------------------------------------
if [[ -n "${LINKED_CRATES:-}" ]]; then
  link "$lib.symbols"
  nm "$lib.symbols" > symbols.txt
  strings -a "$lib" > strings.txt
  strings -a "$lib.symbols" > debug-strings.txt
  echo "==> crates (what shows each of them: scripts/linked-crates.py):"
  python3 "$ROOT/scripts/linked-crates.py" symbols.txt strings.txt debug-strings.txt "$src/Cargo.lock"
fi

# --- stage --------------------------------------------------------------------
out="${DEST_DIR:-$ROOT/lib/$pair}"
rm -rf "$out"
mkdir -p "$out"
cp "$lib" "$out/$lib"
chmod 755 "$out/$lib"
echo "==> staged: $out/$lib, $(size "$out/$lib") bytes, sha256 $(sha256 "$out/$lib")"
echo "OK: AccessKit $VERSION -> $pair"
