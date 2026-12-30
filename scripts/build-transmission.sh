#!/bin/zsh
# Rebuilds Vendor/Transmission/transmission-daemon, the engine behind Torrents: a universal binary that
# links only libraries macOS ships. The result is committed, so this is only needed to change its version.
#
#   scripts/build-transmission.sh        (needs `brew install cmake`)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=4.1.5
SHA256=187b86e72850fad36d0cc29ec8a7e7983668c497c674c09247be881efe386105
WORK=$PWD/.build/transmission
OUT=$PWD/Vendor/Transmission
TARBALL="$WORK/transmission-$VERSION.tar.xz"

mkdir -p "$WORK" "$OUT"
[[ -f $TARBALL ]] || curl -fL -o "$TARBALL" \
  "https://github.com/transmission/transmission/releases/download/$VERSION/transmission-$VERSION.tar.xz"
echo "$SHA256  $TARBALL" | shasum -a 256 -c -

rm -rf "$WORK/src" "$WORK/build-arm64" "$WORK/build-x86_64"
mkdir "$WORK/src"
tar -xf "$TARBALL" -C "$WORK/src" --strip-components 1

# Each architecture is configured on its own: the bundled libraries probe the CPU at that point. The two
# builds run side by side, on half the cores each.
JOBS=$(( ($(sysctl -n hw.ncpu) + 1) / 2 ))
build() {
  local arch=$1
  # Homebrew is ignored so nothing from /opt/homebrew ends up linked.
  cmake -S "$WORK/src" -B "$WORK/build-$arch" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_SYSTEM_PROCESSOR=$arch \
    -DCMAKE_OSX_ARCHITECTURES=$arch -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" \
    -DENABLE_DAEMON=ON -DENABLE_MAC=OFF -DENABLE_GTK=OFF -DENABLE_QT=OFF -DENABLE_UTILS=OFF \
    -DENABLE_CLI=OFF -DENABLE_TESTS=OFF -DENABLE_NLS=OFF -DINSTALL_WEB=OFF -DREBUILD_WEB=OFF \
    -DINSTALL_DOC=OFF -DWITH_CRYPTO=ccrypto \
    -DUSE_SYSTEM_EVENT2=OFF -DUSE_SYSTEM_DEFLATE=OFF -DUSE_SYSTEM_DHT=OFF -DUSE_SYSTEM_MINIUPNPC=OFF \
    -DUSE_SYSTEM_NATPMP=OFF -DUSE_SYSTEM_UTP=OFF -DUSE_SYSTEM_B64=OFF -DUSE_SYSTEM_PSL=OFF &&
  cmake --build "$WORK/build-$arch" --target transmission-daemon -j "$JOBS"
}
echo "==> Building arm64 and x86_64 (logs in $WORK)"
build arm64 >"$WORK/arm64.log" 2>&1 & ARM=$!
build x86_64 >"$WORK/x86_64.log" 2>&1 & INTEL=$!
FAILED=0
wait $ARM || { tail -30 "$WORK/arm64.log" >&2; FAILED=1; }
wait $INTEL || { tail -30 "$WORK/x86_64.log" >&2; FAILED=1; }
(( FAILED == 0 )) || exit 1

lipo -create "$WORK/build-arm64/daemon/transmission-daemon" "$WORK/build-x86_64/daemon/transmission-daemon" \
  -output "$OUT/transmission-daemon"
strip -x "$OUT/transmission-daemon"
codesign --force --sign - "$OUT/transmission-daemon"

# Shipped in the app: the engine's license, where its source is, and the licenses of the libraries inside it.
{
  echo "SuperMinimalTools runs transmission-daemon $VERSION, unmodified, as a separate program for Torrents."
  echo "It is used here under the GNU GPL version 3. Its source code:"
  echo "https://github.com/transmission/transmission/releases/download/$VERSION/transmission-$VERSION.tar.xz"
  echo "The script that builds it: https://github.com/phanvantai/SuperMinimalTools/blob/main/scripts/build-transmission.sh"
  for FILE in COPYING licenses/{gpl-3.0,mit,bsd-3-clause}.txt \
    third-party/{dht/LICENCE,fast_float/LICENSE-MIT,fmt/LICENSE,libb64/LICENSE.md,libdeflate/COPYING} \
    third-party/{libevent/LICENSE,libnatpmp/LICENSE,libpsl/LICENSE,libutp/LICENSE,madler-crcany/LICENSE} \
    third-party/{miniupnp/LICENSE,rapidjson/license.txt,small/LICENSE,utfcpp/LICENSE,wide-integer/LICENSE_1_0.txt}; do
    printf '\n\n======== %s ========\n\n' "$FILE"
    cat "$WORK/src/$FILE"
  done
} > "$OUT/Transmission-License.txt"

if otool -L "$OUT/transmission-daemon" | grep -E '^\s' | grep -vE '^\s+(/usr/lib/|/System/)'; then
  echo "error: links something macOS doesn't ship" >&2
  exit 1
fi
lipo -info "$OUT/transmission-daemon"
