#!/bin/bash
# Build td / tde2e (+ BoringSSL libcrypto used as the "OpenSSL" crypto backend)
# for Mac Catalyst (arm64-apple-ios15.0-macabi).
#
# Reproduces the Bazel genrule //third-party/td:td_build (third-party/td/BUILD)
# and its script third-party/td/build-td-bazel.sh, with the target triple changed
# from arm64-apple-ios13.0 to arm64-apple-ios15.0-macabi and the sysroot changed
# from iPhoneOS.sdk to MacOSX.sdk. BoringSSL crypto is compiled from the
# crypto_sources / crypto_sources_asm lists in third-party/boringssl/BUILD.generated.bzl
# with the copts of the //third-party/boringssl:crypto cc_library.
#
# Usage: bash td.sh            (full clean build)
#        KEEP_WORK=1 bash td.sh (keep an existing work dir, re-run cmake/ninja incrementally)
set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
WORK="$REPO/catalyst-build/native-work/td"
OUT="$REPO/catalyst-build/native/third-party/td"

TRIPLE="arm64-apple-ios15.0-macabi"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
TOOLCHAIN_BIN="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/bin"
CLANG="$TOOLCHAIN_BIN/clang"
CLANGXX="$TOOLCHAIN_BIN/clang++"
LIBTOOL="$TOOLCHAIN_BIN/libtool"
NCPU="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"

if [ -z "${KEEP_WORK:-}" ]; then
  rm -rf "$WORK"
fi
mkdir -p "$WORK"
echo "=== td.sh start $(date)  SDK=$SDK  cmake=$(cmake --version | head -1)"
T0=$(date +%s)

# ---------------------------------------------------------------------------
# 1) BoringSSL libcrypto for macabi (stand-in for //third-party/boringssl:crypto)
# ---------------------------------------------------------------------------
BSSL_SRC="$REPO/third-party/boringssl"
BSSL="$WORK/boringssl"            # copy of the sources (never build in the repo tree)
BSSL_OBJ="$WORK/boringssl-obj"
if [ ! -f "$BSSL/libcrypto.a" ]; then
  rm -rf "$BSSL" "$BSSL_OBJ"; mkdir -p "$BSSL" "$BSSL_OBJ"
  cp -R "$BSSL_SRC/src" "$BSSL/src"
  cp -R "$BSSL_SRC/apple-aarch64" "$BSSL/apple-aarch64"
  cp "$BSSL_SRC/err_data.c" "$BSSL/"
  cp "$BSSL_SRC/BUILD.generated.bzl" "$BSSL/"

  # Extract the lists from BUILD.generated.bzl (python -I: no site/env imports).
  python3 -I - "$BSSL/BUILD.generated.bzl" "$BSSL" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
def lst(name):
    m = re.search(r'^%s = \[(.*?)^\]' % re.escape(name), text, re.S | re.M)
    return re.findall(r'"([^"]+)"', m.group(1))
out = sys.argv[2]
open(out + "/crypto_sources.txt", "w").write("\n".join(lst("crypto_sources")) + "\n")
# crypto_sources_asm lists every platform's gas files; all are #ifdef-guarded and the
# non-matching ones assemble to empty objects under Bazel. Only the arm64 Apple ones
# carry code for this target, so only those are copied and assembled.
asm = [a for a in lst("crypto_sources_asm") if a.startswith("apple-aarch64/")]
open(out + "/crypto_sources_asm.txt", "w").write("\n".join(asm) + "\n")
open(out + "/crypto_headers.txt", "w").write("\n".join(lst("crypto_headers")) + "\n")
print("crypto_sources=%d crypto_sources_asm(apple-aarch64)=%d/%d crypto_headers=%d" %
      (len(lst("crypto_sources")), len(asm), len(lst("crypto_sources_asm")), len(lst("crypto_headers"))))
PY

  # copts of //third-party/boringssl:crypto (boringssl_copts_c11, minus -Werror;
  # Bazel's own -O/-g come from the compilation mode, we build Release: -O2 -DNDEBUG).
  BSSL_CFLAGS=(-target "$TRIPLE" -isysroot "$SDK" -arch arm64
               -O2 -DNDEBUG -fPIC
               -DBORINGSSL_IMPLEMENTATION
               -Wa,--noexecstack -Wall -Wformat=2 -Wsign-compare -Wmissing-field-initializers
               -Wwrite-strings -Wshadow -fno-common
               -I"$BSSL/src/include" -pthread)
  BSSL_CFLAGS_C11=(-std=c11 -Wmissing-prototypes -Wold-style-definition -Wstrict-prototypes)

  echo "=== compiling BoringSSL crypto ($(wc -l < "$BSSL/crypto_sources.txt") C, $(wc -l < "$BSSL/crypto_sources_asm.txt") asm)"
  printf '%s\n' "${BSSL_CFLAGS[@]}" > "$BSSL/cflags.txt"
  printf '%s\n' "${BSSL_CFLAGS_C11[@]}" > "$BSSL/cflags_c11.txt"
  cat > "$BSSL/compile_one.sh" <<EOS
#!/bin/bash
# compiles one BoringSSL source (relative to $BSSL) into $BSSL_OBJ (bash 3.2 compatible)
set -e
src="\$1"
obj="$BSSL_OBJ/\$(echo "\$src" | tr '/' '_').o"
flags=(); while IFS= read -r f; do flags+=("\$f"); done < "$BSSL/cflags.txt"
case "\$src" in
  *.S) ;;
  *)   while IFS= read -r f; do flags+=("\$f"); done < "$BSSL/cflags_c11.txt" ;;
esac
exec "$CLANG" "\${flags[@]}" -c "$BSSL/\$src" -o "\$obj"
EOS
  chmod +x "$BSSL/compile_one.sh"
  cat "$BSSL/crypto_sources.txt" "$BSSL/crypto_sources_asm.txt" | xargs -P "$NCPU" -n 1 "$BSSL/compile_one.sh"
  # Bazel archives with libtool -static -D -no_warning_for_no_symbols (see libcrypto.a-0.params)
  "$LIBTOOL" -static -D -no_warning_for_no_symbols -o "$BSSL/libcrypto.a" "$BSSL_OBJ"/*.o
  echo "=== libcrypto.a built: $(ls -la "$BSSL/libcrypto.a")"
fi
T1=$(date +%s); echo "=== boringssl done in $((T1-T0)) s"

# ---------------------------------------------------------------------------
# 2) Fake "openssl" prefix exactly like the genrule lays it out
# ---------------------------------------------------------------------------
BUILD_DIR="$WORK/build_macabi"
OPENSSL_DIR="$BUILD_DIR/openssl"
rm -rf "$BUILD_DIR"; mkdir -p "$OPENSSL_DIR/lib" "$OPENSSL_DIR/src/include/openssl/experimental"
cp "$BSSL/libcrypto.a" "$OPENSSL_DIR/lib/libcrypto.a"
while read -r h; do
  [ -n "$h" ] && cp -f "$BSSL_SRC/$h" "$OPENSSL_DIR/$h"
done < "$BSSL/crypto_headers.txt"

# ---------------------------------------------------------------------------
# 3) td: host codegen, then cross build (== build-td-bazel.sh with macabi triple)
# ---------------------------------------------------------------------------
cp -R "$REPO/third-party/td/td" "$BUILD_DIR/td"
mkdir -p "$BUILD_DIR/Public/td"

options=(
  -DOPENSSL_FOUND=1
  -DOPENSSL_CRYPTO_LIBRARY="$OPENSSL_DIR/lib/libcrypto.a"
  -DOPENSSL_INCLUDE_DIR="$OPENSSL_DIR/src/include"
  -DCMAKE_BUILD_TYPE=Release
  -DIOS_DEPLOYMENT_TARGET=13.0
)

cd "$BUILD_DIR"
echo "=== td: generating sources (host cmake)"
mkdir native-build && cd native-build
cmake -G Ninja -DTD_GENERATE_SOURCE_FILES=ON ../td
cmake --build . -- -j"$NCPU"
cd ..
T2=$(date +%s); echo "=== td codegen done in $((T2-T1)) s"

# build-td-bazel.sh: arm64 -> "-arch arm64 --target=arm64-apple-ios13.0 -miphoneos-version-min=13.0 -w"
# macabi: the triple carries the minimum version, there is no -m*-version-min flag for Catalyst.
export CFLAGS="-arch arm64 --target=$TRIPLE -w"
export CXXFLAGS="$CFLAGS"

mkdir build && cd build
cat > toolchain.cmake <<EOT
set(CMAKE_SYSTEM_NAME Darwin)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER $CLANG)
set(CMAKE_CXX_COMPILER $CLANGXX)
EOT
echo "=== td: cross configure for $TRIPLE"
cmake -G Ninja -DCMAKE_TOOLCHAIN_FILE=toolchain.cmake -DCMAKE_OSX_SYSROOT="$SDK" ../td "${options[@]}"
ninja -j"$NCPU" tde2e
T3=$(date +%s); echo "=== td cross build done in $((T3-T2)) s"

# ---------------------------------------------------------------------------
# 4) Outputs at the genrule's outs paths (bazel-bin/third-party/td/Public/td/...)
# ---------------------------------------------------------------------------
mkdir -p "$OUT/Public/td/td/e2e" "$OUT/Public/td/lib" "$OUT/openssl/lib"
for h in td/e2e/e2e_api.h td/e2e/e2e_errors.h; do
  cp -f "$BUILD_DIR/td/tde2e/$h" "$OUT/Public/td/$h"
done
cp -f "$BUILD_DIR/build/tde2e/libtde2e.a"   "$OUT/Public/td/lib/libtde2e.a"
cp -f "$BUILD_DIR/build/tdutils/libtdutils.a" "$OUT/Public/td/lib/libtdutils.a"
# Extra (not a genrule out): the macabi BoringSSL crypto td was linked against,
# same layout as bazel-bin/third-party/td/build_arm64/openssl/.
rm -rf "$OUT/openssl"; cp -R "$OPENSSL_DIR" "$OUT/openssl"

# ---------------------------------------------------------------------------
# 5) Verification
# ---------------------------------------------------------------------------
echo "=== verification"
set +o pipefail   # grep -c / head close pipes early; that is not a failure
for a in "$OUT/Public/td/lib/libtde2e.a" "$OUT/Public/td/lib/libtdutils.a" "$OUT/openssl/lib/libcrypto.a"; do
  echo "--- $a ($(stat -f %z "$a") bytes)"
  echo "lipo -archs: $(lipo -archs "$a")"
  otool -l "$a" | grep -A4 LC_BUILD_VERSION | grep -E 'platform|minos|sdk' | sort | uniq -c
done
echo "--- key symbols"
echo "libtde2e.a defined T symbols: $(nm -gU "$OUT/Public/td/lib/libtde2e.a" 2>/dev/null | grep -c ' T ')"
echo "libtdutils.a defined T symbols: $(nm -gU "$OUT/Public/td/lib/libtdutils.a" 2>/dev/null | grep -c ' T ')"
echo "libtde2e.a tde2e_api:: public functions: $(nm -gU "$OUT/Public/td/lib/libtde2e.a" 2>/dev/null | grep -c ' T __ZN9tde2e_api')"
nm -gU "$OUT/Public/td/lib/libtde2e.a" 2>/dev/null | grep -E ' T __ZN9tde2e_api(11call_create|33key_generate_temporary_private_key|12error_string)E' | sort -u
nm -gU "$OUT/Public/td/lib/libtdutils.a" 2>/dev/null | grep -E ' T __ZN2td(6sha2561?|12Random12secure_bytes|9hmac_sha256)' | sort -u
nm -gU "$OUT/openssl/lib/libcrypto.a" 2>/dev/null | grep -E ' T _(SHA256|EVP_EncryptInit_ex|X25519|ED25519_sign|RAND_bytes|BN_new)$' | sort -u

# ---------------------------------------------------------------------------
# 6) Link-and-run smoke test: a Catalyst executable using tde2e -> tdutils -> libcrypto
# ---------------------------------------------------------------------------
LT="$WORK/linktest"; mkdir -p "$LT"
cat > "$LT/main.cpp" <<'EOC'
#include "td/e2e/e2e_api.h"
#include <cstdio>
int main() {
  auto k = tde2e_api::key_generate_temporary_private_key();
  if (!k.is_ok()) { std::printf("key_generate failed\n"); return 1; }
  auto pub = tde2e_api::key_to_public_key(k.value());
  if (!pub.is_ok()) { std::printf("key_to_public_key failed\n"); return 1; }
  auto words = tde2e_api::key_to_words(k.value());
  std::printf("tde2e smoke test ok: key=%lld pub_bytes=%zu words_ok=%d err=%s\n", (long long)k.value(),
              pub.value().size(), (int)words.is_ok(), tde2e_api::error_string(tde2e_api::ErrorCode::UnknownError).data());
  return 0;
}
EOC
"$CLANGXX" -target "$TRIPLE" -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
  -std=c++17 -I "$OUT/Public/td" "$LT/main.cpp" \
  "$OUT/Public/td/lib/libtde2e.a" "$OUT/Public/td/lib/libtdutils.a" "$OUT/openssl/lib/libcrypto.a" -lz -o "$LT/linktest"
echo "linktest: $(otool -l "$LT/linktest" | grep -A4 LC_BUILD_VERSION | grep -E 'platform|minos' | tr -s ' ' | tr '\n' ' ')"
"$LT/linktest"
T4=$(date +%s)
echo "=== td.sh finished $(date): total $((T4-T0)) s (boringssl $((T1-T0)) s, codegen $((T2-T1)) s, cross $((T3-T2)) s)"
