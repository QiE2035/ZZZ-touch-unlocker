#!/usr/bin/env bash
# check-dwproton-touch -- does the system dwproton deliver WM_TOUCH?
#
# The touch-unlocker needs a runtime whose win32u implements the touch window
# API. This script tests the bundled Wine inside the system Proton runtime and
# reports PASS/FAIL.
#
#   scripts/check-dwproton-touch.sh                    # system dwproton runtime
#   scripts/check-dwproton-touch.sh --proton-dir DIR   # explicit runtime root
#   scripts/check-dwproton-touch.sh --manual           # touch it yourself
#   scripts/check-dwproton-touch.sh --keep             # keep probe prefix
#
# Exit codes: 0 touch works, 1 touch does not work, 2 usage/setup problem.
set -uo pipefail

SELF_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd -- "$SELF_DIR/.." && pwd)

CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/zzz-touch-probe
PROTON_DIR=${ZZZ_PROTON_DIR:-/usr/share/steam/compatibilitytools.d/dwproton}
SECONDS_=${SECONDS_:-10}
MANUAL=0
KEEP=0

die() { printf 'check-dwproton-touch: %s\n' "$*" >&2; exit 2; }
say() { printf '\n== %s\n' "$*"; }

usage() {
    sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
    case "$1" in
        --proton-dir)
            [ $# -ge 2 ] || die "--proton-dir needs a value"
            PROTON_DIR=$2; shift 2 ;;
        --proton-dir=*) PROTON_DIR=${1#*=}; shift ;;
        --seconds)
            [ $# -ge 2 ] || die "--seconds needs a value"
            SECONDS_=$2; shift 2 ;;
        --seconds=*) SECONDS_=${1#*=}; shift ;;
        --manual) MANUAL=1; shift ;;
        --keep) KEEP=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done

WINE=$PROTON_DIR/files/bin/wine
[ -x "$WINE" ] || die "dwproton runtime wine not found: $WINE (use --proton-dir)"
WINEPREFIX=${ZZZ_PROBE_PREFIX:-$CACHE/prefix}
PROBE_EXE=$CACHE/touch-probe.exe
TAP_BIN=$CACHE/uinput-tap

say "dwproton runtime"
echo "  runtime = $PROTON_DIR"
echo "  wine    = $WINE"
echo "  prefix  = $WINEPREFIX"

# ---------------------------------------------------------------------------
# build the helpers when needed
# ---------------------------------------------------------------------------
mkdir -p "$CACHE" || die "cannot create $CACHE"

if [ ! -x "$PROBE_EXE" ] || [ "$REPO/proton/touch-probe.c" -nt "$PROBE_EXE" ]; then
    command -v x86_64-w64-mingw32-gcc >/dev/null || die "x86_64-w64-mingw32-gcc missing"
    x86_64-w64-mingw32-gcc -O2 -o "$PROBE_EXE" "$REPO/proton/touch-probe.c" -luser32 -lgdi32 \
        || die "failed to build touch-probe.exe"
fi
if [ "$MANUAL" = 0 ]; then
    if [ ! -x "$TAP_BIN" ] || [ "$REPO/proton/uinput-tap.c" -nt "$TAP_BIN" ]; then
        gcc -O2 -o "$TAP_BIN" "$REPO/proton/uinput-tap.c" || die "failed to build uinput-tap"
    fi
    [ -w /dev/uinput ] || die "/dev/uinput not writable; rerun with --manual"
fi

# ---------------------------------------------------------------------------
# run the probe
# ---------------------------------------------------------------------------
LOG=$CACHE/probe.log
: >"$LOG"

export WINEPREFIX
"$WINE" "$PROBE_EXE" --seconds "$SECONDS_" >"$LOG" 2>&1 &
WPID=$!

# wait for the window to be up before injecting
listening=0
for _ in $(seq 1 300); do
    if grep -q "listening" "$LOG" 2>/dev/null; then listening=1; break; fi
    kill -0 "$WPID" 2>/dev/null || break
    sleep 0.1
done
if [ "$listening" = 0 ]; then
    kill "$WPID" 2>/dev/null
    wait "$WPID" 2>/dev/null
    say "probe did not come up"
    grep -a "RegisterTouchWindow\|IsTouchWindow\|SM_DIGITIZER" "$LOG" | sed 's/^/  /'
    [ "$KEEP" = 1 ] || rm -rf "$WINEPREFIX" 2>/dev/null
    printf '\ncheck-dwproton-touch: could not start the touch probe under this runtime\n' >&2
    exit 2
fi

if [ "$MANUAL" = 1 ]; then
    echo
    echo "  >>> touch the black window that is on screen now (you have ${SECONDS_}s)"
else
    sleep 0.4
    "$TAP_BIN" --x 16383 --y 16383 --hold 300 >/dev/null 2>&1 \
        || die "uinput-tap failed"
    sleep 0.4
    "$TAP_BIN" --x 12000 --y 9000 --hold 200 >/dev/null 2>&1 || true
fi

wait "$WPID"
RC=$?

sed -n '/zzz-touch-probe/,$p' "$LOG" | sed 's/^/  /'

say "verdict"
if [ "$RC" = 0 ]; then
    printf '  \033[32mPASS\033[0m dwproton delivers WM_TOUCH\n'
    [ "$KEEP" = 1 ] || rm -rf "$WINEPREFIX" 2>/dev/null
    exit 0
fi
printf '  \033[31mFAIL\033[0m dwproton does not deliver WM_TOUCH\n'
echo "         RegisterTouchWindow/IsTouchWindow may be fixme stubs in this build;"
echo "         update dwproton or test another runtime."
[ "$KEEP" = 1 ] || rm -rf "$WINEPREFIX" 2>/dev/null
exit 1
