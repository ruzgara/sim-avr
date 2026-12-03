#!/usr/bin/env bash
# simulation/build-avr-gdb.sh - build avr-gdb with Python support from the GNU source.
# Called by setup on systems whose avr-gdb has no Python (Ubuntu 22.04 and older ship gdb 7.7),
# which the I/O pane and the stopwatch need.
#
#   build-avr-gdb.sh
#
# Installs into ~/.local/opt/avr-gdb (for this user, shared by every project; no sudo).
# Remove it with: rm -rf ~/.local/opt/avr-gdb
# The source and build files go to a temporary folder that is deleted afterwards, also on failure.
# Needs: a C++ compiler, curl, xz, and the python3, ncurses, gmp, mpfr and expat headers.
set -euo pipefail

GDB_VERSION=15.2
URL="https://ftp.gnu.org/gnu/gdb/gdb-$GDB_VERSION.tar.xz"
PREFIX="$HOME/.local/opt/avr-gdb"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/avr-gdb-build.XXXXXX")"
LOG="$WORK/build.log"
done_ok=

finish() {
    if [[ -z "$done_ok" ]]; then
        if [[ -f "$LOG" ]]; then
            echo "--- last lines of the build log:" >&2
            tail -n 25 "$LOG" >&2
        fi
        echo "error: building avr-gdb failed; nothing was installed" >&2
        rm -rf "$PREFIX"
    fi
    rm -rf "$WORK"
}
trap finish EXIT

jobs="$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2)"

echo "Downloading gdb $GDB_VERSION"
curl -fL --progress-bar "$URL" | tar -xJ -C "$WORK"

echo "Configuring (log: $LOG)"
mkdir "$WORK/build"
cd "$WORK/build"
# Only gdb itself, for the AVR target; MAKEINFO=true skips the documentation
"../gdb-$GDB_VERSION/configure" --target=avr --prefix="$PREFIX" \
    --with-python=python3 --enable-tui --with-expat \
    --disable-nls --disable-werror --disable-sim --without-guile \
    --disable-binutils --disable-ld --disable-gas --disable-gprof --disable-gprofng \
    --disable-gold --disable-gdbserver >"$LOG" 2>&1

echo "Compiling with $jobs jobs (a few minutes)"
make -j"$jobs" all-gdb MAKEINFO=true >>"$LOG" 2>&1

echo "Installing into $PREFIX"
rm -rf "$PREFIX"
make install-gdb MAKEINFO=true >>"$LOG" 2>&1
strip "$PREFIX/bin/avr-gdb" 2>/dev/null || true

# The point of the build: Python with TUI windows (the I/O pane)
if ! "$PREFIX/bin/avr-gdb" -batch \
        -ex 'python import gdb; assert hasattr(gdb, "register_window_type")' >>"$LOG" 2>&1; then
    echo "error: the new avr-gdb has no working Python support" >&2
    exit 1
fi

done_ok=1
echo "Installed avr-gdb $GDB_VERSION in $PREFIX"
echo "(for this user, shared by all projects; remove it with: rm -rf $PREFIX)"
