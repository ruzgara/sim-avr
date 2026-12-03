#!/usr/bin/env bash
# simulation/build.sh - assemble programs. Every .s / .S in the project folder is its own program,
# named after the file (blink.s -> blink). Build output is temporary: nothing is left behind.
#
#   build.sh [program]   check that the program (default: all of them) assembles, and show its size
#
# run.sh and upload.sh source this file for resolve_source and assemble.
# Settings come from avr.mk as environment variables (MCU).

# Print the project's sources, one per line, sorted. Globs match case-sensitively, so foo.S is
# only listed as foo.S even on macOS's case-insensitive disk.
list_sources() {
    local f
    for f in *.s *.S; do
        [[ -f "$f" ]] && printf '%s\n' "$f"
    done | LC_ALL=C sort
}

list_programs() {   # for error messages: "  make run blink"
    local cmd="$1" f
    while IFS= read -r f; do
        printf '         make %s %s\n' "$cmd" "${f%.*}"
    done < <(list_sources)
}

# resolve_source CMD [NAME] -> print the source file for program NAME (blink, blink.s or blink.S).
# Without a NAME, the folder must contain exactly one program.
resolve_source() {
    local cmd="$1" name="${2:-}" sources=() matches=() f
    while IFS= read -r f; do sources+=("$f"); done < <(list_sources)

    if ((${#sources[@]} == 0)); then
        echo "error: no .s or .S file in $(pwd)" >&2
        return 1
    fi
    if [[ "$name" == *" "* ]]; then
        echo "error: name one program at a time (got: $name)" >&2
        return 1
    fi
    if [[ -z "$name" ]]; then
        if ((${#sources[@]} == 1)); then
            printf '%s\n' "${sources[0]}"
            return
        fi
        echo "error: this folder has more than one program, pick one:" >&2
        list_programs "$cmd" >&2
        return 1
    fi

    for f in "${sources[@]}"; do
        if [[ "$f" == "$name" || "${f%.*}" == "$name" ]]; then
            matches+=("$f")
        fi
    done
    if ((${#matches[@]} == 1)); then
        printf '%s\n' "${matches[0]}"
        return
    fi
    if ((${#matches[@]} > 1)); then
        echo "error: both ${matches[*]} exist - rename one, or give the full file name" >&2
    else
        echo "error: no program '$name' here. The programs are:" >&2
        list_programs "$cmd" >&2
    fi
    return 1
}

# assemble SRC OUTDIR -> OUTDIR/NAME.elf and OUTDIR/NAME.hex
# .s is plain assembly; .S goes through the C preprocessor first (#include <avr/io.h>, #define).
# No C startup code or libraries: the program starts at address 0 with your own code.
assemble() {
    local src="$1" out="$2" name lang
    name="${src%.*}"
    case "$src" in
        *.S) lang=assembler-with-cpp ;;
        *)   lang=assembler ;;
    esac
    # && so that a failed assembly stops here even where set -e is off (inside an if)
    avr-gcc -mmcu="$MCU" -g -nostartfiles -nostdlib -x "$lang" "$src" -o "$out/$name.elf" &&
    avr-objcopy -O ihex -R .eeprom "$out/$name.elf" "$out/$name.hex"
}

# Run directly (make / make blink): assemble each program into a temporary folder, show its
# size, and delete the output again.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
    : "${MCU:?}"
    PROGRAM="${PROGRAM:-}"

    if [[ -n "$PROGRAM" ]]; then
        srcs=("$(resolve_source build "$PROGRAM")")
    else
        srcs=()
        while IFS= read -r f; do srcs+=("$f"); done < <(list_sources)
        if ((${#srcs[@]} == 0)); then
            echo "error: no .s or .S file in $(pwd)" >&2
            exit 1
        fi
    fi

    out="$(mktemp -d "${TMPDIR:-/tmp}/sim-avr.XXXXXX")"
    trap 'rm -rf "$out"' EXIT
    # Check every program even if one fails, then show the sizes of those that assembled
    elfs=() failed=()
    for src in "${srcs[@]}"; do
        if assemble "$src" "$out"; then
            elfs+=("$out/${src%.*}.elf")
        else
            failed+=("$src")
        fi
    done
    if ((${#elfs[@]})); then
        avr-size "${elfs[@]}" | sed "s|$out/||"
    fi
    if ((${#failed[@]})); then
        echo "error: failed to assemble: ${failed[*]}" >&2
        exit 1
    fi
fi
