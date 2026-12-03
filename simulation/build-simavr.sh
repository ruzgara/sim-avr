#!/usr/bin/env bash
# simulation/build-simavr.sh - build simavr from source, for the simulator launcher.
# Called by setup on systems whose simavr package is older than 1.8 (Ubuntu 22.04 ships 1.6),
# which runs at a fraction of real time while gdb is attached.
#
#   build-simavr.sh
#
# Installs into ~/.local/opt/simavr (for this user, shared by every project; no sudo).
# avr.mk links the launcher against it when it is there. Remove it with: rm -rf ~/.local/opt/simavr
# The source and build files go to a temporary folder that is deleted afterwards, also on failure.
# Needs: a C compiler, make, curl, pkg-config, the libelf headers and avr-gcc with avr-libc.
set -euo pipefail

SIMAVR_VERSION=1.8
URL="https://github.com/buserror/simavr/archive/refs/tags/v$SIMAVR_VERSION.tar.gz"
PREFIX="$HOME/.local/opt/simavr"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/simavr-build.XXXXXX")"
LOG="$WORK/build.log"
done_ok=

finish() {
    if [[ -z "$done_ok" ]]; then
        if [[ -f "$LOG" ]]; then
            echo "--- last lines of the build log:" >&2
            tail -n 25 "$LOG" >&2
        fi
        echo "error: building simavr failed; nothing was installed" >&2
        rm -rf "$PREFIX"
    fi
    rm -rf "$WORK"
}
trap finish EXIT

echo "Downloading simavr $SIMAVR_VERSION"
curl -fL --progress-bar "$URL" | tar -xz -C "$WORK"
cd "$WORK/simavr-$SIMAVR_VERSION"

echo "Compiling (log: $LOG)"
# Not in parallel: simavr generates a header the other files need, and -j races it
make -C simavr RELEASE=1 >"$LOG" 2>&1

echo "Installing into $PREFIX"
rm -rf "$PREFIX"
make -C simavr RELEASE=1 install DESTDIR="$PREFIX" >>"$LOG" 2>&1

if [[ ! -f "$PREFIX/lib/libsimavr.a" || ! -f "$PREFIX/include/simavr/sim_avr.h" ]]; then
    echo "error: the install has no libsimavr.a / sim_avr.h" >&2
    exit 1
fi

done_ok=1
echo "Installed simavr $SIMAVR_VERSION in $PREFIX"
echo "(for this user, shared by all projects; remove it with: rm -rf $PREFIX)"
