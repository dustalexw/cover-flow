#!/bin/bash
# Builds aacgain 2.0.0 from https://github.com/dgilman/aacgain (Homebrew no longer has it)
# and puts it where Cover Flow looks for it:
#   ~/Library/Application Support/CoverFlow/Tools/aacgain
# Then runs Cover Flow's volume tests against it. Output: build-aacgain.log.
# Double-click in Finder, or run ./build-aacgain.command.
cd "$(dirname "$0")" || exit 1
ROOT="$PWD"
LOG="$ROOT/build-aacgain.log"
STATUS="$ROOT/build-aacgain.status"
SRC="$ROOT/.build/vendor/aacgain-src"
# The commit Cover Flow's tests were run against.
COMMIT=9f9ae95a20197d1072994dbd89672bba2904bdb5
DEST="$HOME/Library/Application Support/CoverFlow/Tools"
export PATH="/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:$PATH"

fail() { echo "FAILED: $1" | tee -a "$LOG"; echo "FAILED $1" > "$STATUS"; exit 1; }

echo running > "$STATUS"
echo "== aacgain build started $(date)" > "$LOG"
echo "Building aacgain. Details go to build-aacgain.log…"

# faad2 and mp4v2 are configured with autotools, which macOS doesn't include.
NEEDED=()
command -v autoreconf >/dev/null || NEEDED+=(autoconf)
command -v automake >/dev/null || NEEDED+=(automake)
command -v glibtoolize >/dev/null || NEEDED+=(libtool)
if [ ${#NEEDED[@]} -gt 0 ]; then
  command -v brew >/dev/null || fail "autotools missing (${NEEDED[*]}) and Homebrew not found"
  echo "Installing build tools with Homebrew: ${NEEDED[*]}"
  brew install "${NEEDED[@]}" >> "$LOG" 2>&1 || fail "brew install ${NEEDED[*]}"
fi
CMAKE="$(command -v cmake)"
[ -x "$CMAKE" ] || CMAKE="$ROOT/.build/vendor/cmake-4.1.2-macos-universal/CMake.app/Contents/bin/cmake"
[ -x "$CMAKE" ] || fail "cmake not found"

(
  if [ ! -d "$SRC/.git" ]; then
    git clone https://github.com/dgilman/aacgain "$SRC" || exit 11
  fi
  git -C "$SRC" checkout -q "$COMMIT" || exit 12
  git -C "$SRC" submodule update --init --recursive || exit 13
  # Start clean: faad2 and mp4v2 build inside their own source folders.
  rm -rf "$SRC/build"
  git -C "$SRC" submodule foreach --quiet 'git clean -fdxq' || exit 16
  # faad2's command-line front end is pre-C99 code, which a current clang rejects under
  # the C23 default that autoconf now picks. C17 still accepts it.
  export CFLAGS="-O2 -std=gnu17"
  "$CMAKE" -S "$SRC" -B "$SRC/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 || exit 14
  "$CMAKE" --build "$SRC/build" || exit 15
) >> "$LOG" 2>&1
rc=$?
[ $rc -eq 0 ] || fail "build step $rc (see build-aacgain.log)"

mkdir -p "$DEST" || fail "could not create $DEST"
cp "$SRC/build/aacgain/aacgain" "$DEST/aacgain" || fail "could not copy aacgain"
{
  echo "== installed"
  ls -l "$DEST/aacgain"
  file "$DEST/aacgain"
  "$DEST/aacgain" -v
  WORK="$(mktemp -d)"
  cp Tests/CoverFlowTests/Fixtures/gain-quiet.m4a Tests/CoverFlowTests/Fixtures/gain-loud.m4a "$WORK/"
  echo "== analysis of the two test songs"
  "$DEST/aacgain" -s s -q -o "$WORK/gain-quiet.m4a" "$WORK/gain-loud.m4a"
  echo "ANALYSIS_RC=$?"
  echo "== Cover Flow volume tests"
  export CLANG_MODULE_CACHE_PATH="$ROOT/.build/module-cache"
  export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
  xcrun swift test --disable-sandbox --cache-path "$ROOT/.build/swift-cache" -Xswiftc -module-cache-path -Xswiftc "$CLANG_MODULE_CACHE_PATH" --filter VolumeGain > "$ROOT/volume-check.full.log" 2>&1
  echo "TEST_RC=$?"
  grep -E "error|Executed|passed|failed|skipped|Fatal|Build complete" "$ROOT/volume-check.full.log" | tail -40
  echo "== finished $(date)"
} >> "$LOG" 2>&1
echo OK > "$STATUS"
echo "Done. aacgain is in $DEST"
