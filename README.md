# sim-avr

Simulate and debug ATmega328P (Arduino Nano) assembly projects with one command:
simavr-based simulator + avr-gdb (with an I/O register pane) + a Wokwi-style circuit viewer,
side by side in one browser page, all driven by the same simulation.

Works on macOS and Ubuntu (Windows: use WSL).

![make run: avr-gdb with the I/O register pane on the left, the circuit viewer on the right](docs/screenshot.png)

## Install: global

Clone the kit once, anywhere:

```sh
git clone https://github.com/ruzgara/sim-avr ~/sim-avr
```

## Install: per project

Without cloning, download the latest `simulation/` folder straight into the project:

```sh
curl -L https://github.com/ruzgara/sim-avr/archive/master.tar.gz \
  | tar -xz --strip-components=1 sim-avr-master/simulation
```

## New project

Each project gets its own copy of the `simulation/` folder:

```sh
mkdir myproject && cd myproject
cp -R ~/sim-avr/simulation .  # or the curl command above
./simulation/setup          # checks/installs dependencies, creates Makefile + myproject.s
make run
```

`setup` never overwrites existing files, so it can also be run in a folder that already has a `.s`.
To update a project's kit later, replace its `simulation/` folder with a newer copy (keep your
`simulation/diagram.json`).

## Ubuntu 22.04 and older: avr-gdb with Python

The I/O register pane and the stopwatch are Python code that runs inside gdb, so they need an
`avr-gdb` built with Python (gdb 10 or newer).

- **macOS:** Homebrew's `avr-gdb` has it.
- **Ubuntu 24.04:** its `avr-gdb` has Python, but gdb's own Python modules come with the separate
  `gdb` package, which `setup` offers to install.
- **Ubuntu 22.04 and older:** the `avr-gdb` there is version 7.7, from 2014, without Python. `setup`
  offers to build a recent one from the GNU source:
  - it takes a few minutes, once (about a minute on a fast machine)
  - it installs into `~/.local/opt/avr-gdb`: for your user, shared by all projects, no `sudo`.
    `make run` uses it automatically, ahead of the system `avr-gdb`
  - the download and build files go to a temporary folder that is deleted afterwards, also if the
    build fails
  - it first installs the packages the build needs (compiler, Python/ncurses/GMP/MPFR/expat
    headers) with `sudo apt-get`. `setup` lists them before asking
  - to remove it: `rm -rf ~/.local/opt/avr-gdb`

To opt out, answer no when `setup` asks. Everything else still works: `make run` starts gdb with
the plain register layout and says the I/O pane and stopwatch are missing. To build it later, run
`./simulation/setup` again.

`setup` needs `sudo` only to install missing packages. If everything is already installed, it
runs without it.

## Several programs in one folder

Every `.s` / `.S` in the folder is its own program, named after the file. Name the program after
the command (`blink` and `blink.s` both work):

```sh
make run blink
make run blink_twice
make upload blink_twice
```

With only one program in the folder the name can be left out. With more than one, leaving it out
lists them.

Programs are assembled again on every run, into a temporary folder that is deleted when the
session ends, so no `.o`, `.elf` or `.hex` files collect in the project. The only thing kept is
the compiled simulator in `simulation/build/`.

Code shared by several programs goes in a separate file that each program includes, e.g.
`.include "delay.inc"` (or `#include "delay.inc"` in a `.S` file). Give it an extension other than
`.s` / `.S`, so it isn't taken for a program of its own.

## Usage

By default this tool opens a browser window with gdb debugging the program and the Wokwi-like viewer displaying it. You will need to know the basics of gdb.

[GDB Intro here](https://www.geeksforgeeks.org/c/gdb-step-by-step-introduction/)

> **Note:** the intro starts programs with `run` / `start`. Don't use those here: the program is
> already loaded in the simulator and paused at its first instruction, so just step or continue.

For those familiar with other debuggers, the basics are:

- `si [n]` or `stepi [n]` -> step into (n instructions)
- `ni [n]` or `nexti [n]` -> step over (n instructions)
- `c [n]` -> continue (if stopped at a breakpoint, stop at its nth hit, skipping the ones before)
- `fin` or `finish` -> step out (only works inside a routine entered with `rcall`)
- `b <label>` or `break <label>` -> set a breakpoint, e.g. `b delay`
- `p $r16` or `info registers r16` -> show a register
- `Ctrl-C` -> pause the program while it is running
- `q` or `quit` -> quit gdb (answer `y`), which ends the whole session
- press Enter to repeat the last command

An example debugging session could go like:

```
si
<enter-key>
<enter-key>
si 5
ni
si
<enter-key>
fin
c
c 2
<ctrl-c>
q
y
```

### Timing: the stopwatch

The simulator counts every clock cycle and instruction, so timings are exact: at 16 MHz one
cycle is 62.5 ns, and the time shown is cycles / 16,000,000 (never your computer's clock).
It appears at the top of the AVR I/O pane, as a live clock in the circuit viewer, and with:

- `sw` or `stopwatch` -> show the counters
- `sw reset` -> start a new measurement from here (adds a `reset` line). The **reset** button in
  the circuit viewer does the same; both share one reset point, shown in the pane and the browser

The three lines mean:

- `time` -> total since the program started (only resets when you restart `make run`)
- `lap` -> between the last two stops you saw. Every `c`, `fin`, `si`, `ni` starts a new lap,
  so read it right after the stop you care about
- `reset` -> since the last `sw reset` / reset button

The examples below use the kit's example program (`example/example.s`, a binary counter whose
`delay` is three nested loops with `ldi r20, 20`).

#### Time one call of a routine

Stop when the routine is entered, then step out of it:

```
b delay
c
fin
```

```
lap       246.724 ms
      3,947,584 cyc  2,636,862 ins
```

That is exactly one call of `delay`, from its first instruction through its `ret`. It does not
include the `rcall` that called it (3 cycles). To include it, stop at the call and step over it:

```
b example.s:18      # the line with `rcall delay`
c
ni
```

```
lap       246.724 ms
      3,947,587 cyc  2,636,863 ins
```

#### Time the period between calls

With the breakpoint on `delay`, each `c` runs to the next call, so `lap` is one whole period
(e.g. how long the LEDs show each value): the delay plus the code between calls.

```
c
```

```
lap       246.725 ms
      3,947,598 cyc  2,636,868 ins
```

#### Time several periods

```
sw reset
c 4
```

`c 4` continues until the 4th breakpoint hit from here; `reset` then shows all four periods:

```
reset     986.899 ms
      15,790,392 cyc  10,547,472 ins
```

#### Check it by hand

The stopwatch matches the instruction timings in the ATmega328P datasheet (`dec` 1 cycle, `brne`
2 if taken and 1 if not, `clr`/`ldi` 1, `rcall` 3, `ret` 4). For the example's `delay`:

- inner loop (`dec r18` / `brne`, 256 times): 256 × 3 − 1 = 767 cycles
- middle loop (`clr r18`, inner, `dec r19` / `brne`, 256 times): 256 × 771 − 1 = 197,375 cycles
- outer loop (`clr r19`, middle, `dec r20` / `brne`, N times): N × 197,379 − 1 cycles
- plus `ldi r20, N` (1) and `ret` (4): **197,379 × N + 4 cycles**

With N = 20 that is 3,947,584 cycles = 246.724 ms, exactly what `fin` measured. Each count of N
is 12.336 ms. To hit a target time, work out N (and pad with `nop`s for the last few cycles),
then confirm it with the stopwatch.

`sw` prints the same lines in the command area, which is handy for copying into a report. In the
browser, pressing **reset** while the program is running can be up to 50 ms late (that is how
often the running totals reach the browser); while stopped, and with `sw reset`, it is exact.

## Commands

| command     | what it does                                                         |
|-------------|----------------------------------------------------------------------|
| `make`      | check that every program assembles, and show their sizes             |
| `make blink`| the same, for `blink.s` only                                         |
| `make run`  | browser page: tmux session (avr-gdb `layout avr` + simulator) beside the circuit viewer |
| `make run UI=terminal` | tmux session in this terminal, circuit viewer alone in the browser |
| `make sim`  | tmux in this terminal: avr-gdb + simulator, no viewer                |
| `make view` | simulator running freely + circuit viewer, no gdb (Ctrl-C to stop)   |
| `make upload` | upload the program to a real Nano with avrdude (port found automatically) |
| `make clean`| delete the compiled simulator (rebuilt by the next `make run`)       |

`run`, `sim`, `view` and `upload` take the program's name when the folder has more than one:
`make run blink`.

To make the terminal version the default for a project, add `UI := terminal` to its Makefile.

Quitting gdb (or Ctrl-C in the terminal that ran `make run`) ends the whole session.
Ports: gdb 1234, viewer <http://127.0.0.1:8000/>, terminal (ttyd) 7681.

In the `make run` page:

- the terminal is the real tmux session, served by [ttyd](https://github.com/tsl0922/ttyd);
  `tmux attach -t avr-blink` (for `blink.s`) attaches to it from a normal terminal as well
- drag the bar between the halves to resize
- closing the tab asks first; the session keeps running and reopening the page reconnects
- **Fullscreen** (bottom right): in Chrome/Edge/Brave/Arc it also sends browser shortcuts such as
  Ctrl-W / Ctrl-T to the terminal instead of the browser (hold Esc to leave) - useful on Linux,
  where Ctrl-W would otherwise close the tab

## Uploading to a real Nano

`make upload blink` assembles `blink.s` exactly as `make run blink` does and flashes it with avrdude (`setup` offers to install it).

- The board's USB serial port is found automatically; if there are none or several, give it:
  `make upload PORT=/dev/cu.usbserial-1410` (macOS) or `PORT=/dev/ttyUSB0` (Linux).
- The default is the **old Nano bootloader** (57600 baud), which most clones have. For the new
  bootloader (115200 baud) use `make upload BOOTLOADER=new`, or put `BOOTLOADER := new` in the
  project Makefile. If avrdude can't sync with the board, it suggests the other one.
- Linux: if the port isn't accessible, add yourself to the `dialout` group.

## Existing projects

`setup` leaves an existing `Makefile` alone. If it doesn't include `simulation/avr.mk`, either rename
it (`mv Makefile Makefile.old`) and run `setup` again, or add `include simulation/avr.mk` to it.
A `NAME := ...` line left over from an older version of the kit is no longer used and can be
removed.

## Assembly files: `.s` and `.S`

Sources are built with `avr-gcc`, with no C startup code, so your program starts at address 0
exactly as written.

- `.s` -> plain assembly: define register addresses yourself with `.equ`
- `.S` (capital S) -> run through the C preprocessor first, so `#include`, `#define` and `#if`
  work. On macOS the disk ignores case: rename with `git mv prog.s prog.S`, or via a temporary
  name (`mv prog.s tmp && mv tmp prog.S`)

To use the register names from avr-libc, include `<avr/io.h>`. It defines `PORTB` etc. as
*memory* addresses (`PORTB` = 0x25), but `in`/`out`/`sbi`/`cbi` need *I/O* addresses
(`PORTB` = 0x05). Pick one convention per file:

```asm
#define __SFR_OFFSET 0      /* before the include: PORTB etc. are I/O addresses */
#include <avr/io.h>

    out PORTB, r16          ; in/out/sbi/cbi work as written
    sts PORTB + 0x20, r16   ; lds/sts need the 0x20 offset added back
```

or the standard avr-libc style:

```asm
#include <avr/io.h>

    out _SFR_IO_ADDR(PORTB), r16    ; in/out/sbi/cbi
    sts PORTB, r16                  ; lds/sts use the name as is
```

If you forget, `out PORTB, r16` fails with `Error: operand out of range`.

On `#define` lines use C comments (`/* ... */` or `//`), not `;`: the preprocessor would paste
the `;` into every place the name is used and comment out the rest of those lines.

## The circuit

`simulation/diagram.json` is a Wokwi diagram. Design the circuit on wokwi.com (or edit the file by
hand) and paste the diagram in. The viewer currently understands `wokwi-arduino-nano`,
`wokwi-led` and `wokwi-resistor`.

## How it works

`simulation/build/launcher` is a small C program built on
libsimavr that runs the firmware at real-time speed, serves gdb on :1234 and prints port changes;
`viewer/server.py` relays those to the browser, where `viewer.js` draws the circuit with Wokwi's
open-source part artwork (`@wokwi/elements`, MIT) and lights the LEDs.

`example/` is a test project for developing the kit (its `simulation` is a symlink).
