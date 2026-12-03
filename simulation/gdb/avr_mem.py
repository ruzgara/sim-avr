# avr_mem.py - a gdb TUI pane for browsing the ATmega328P's SRAM and flash.
#
# Load it in avr-gdb with:   source avr_mem.py
# then switch layout with:   layout memory      (back with: layout avr)
#
# The pane refreshes every time the program stops. In SRAM, bytes that changed since the
# previous stop are highlighted. Commands:
#   memory ADDRESS|LABEL     show memory from there (a label picks SRAM or flash by itself)
#   memory sram|flash [ADDRESS|LABEL]
#   memory sp                follow the stack pointer (SRAM)
#   memory x|y|z             follow a pointer register; `memory flash z` follows Z in flash,
#                            which is where lpm reads
#   memory                   show what the pane is showing
# Scroll with the arrow keys / Page Up / Page Down / mouse wheel once the pane has the focus
# (focus avrmem, or click it).

import re

import gdb

DATA_BASE = 0x800000      # avr-gdb puts SRAM / I/O at this address offset
EEPROM_BASE = 0x810000

# Address ranges (inclusive). SRAM here is the whole data space: registers r0-r31 (0x00-0x1F),
# I/O (0x20-0xFF) and the 2 KB of RAM (0x100-0x8FF).
SPACES = {"sram": (0x0000, 0x08FF), "flash": (0x0000, 0x7FFF)}
SRAM_START = 0x100

# Pointer registers that can be followed: name -> (low register, high register)
POINTERS = {"x": (26, 27), "y": (28, 29), "z": (30, 31)}
SPL, SPH = 0x5D, 0x5E

BOLD = "\x1b[1m"
GREEN = "\x1b[32m"
REVERSE = "\x1b[7m"
DIM = "\x1b[2m"
RESET = "\x1b[0m"


def connected():
    try:
        return gdb.selected_inferior().pid != 0
    except gdb.error:
        return False


def read(space, addr, length):
    """Bytes from SRAM or flash, or None if they can't be read."""
    base = DATA_BASE if space == "sram" else 0
    try:
        return bytes(gdb.selected_inferior().read_memory(base + addr, length))
    except (gdb.error, gdb.MemoryError):
        return None


def pointer_value(name):
    """Current value of sp, x, y or z, or None if not connected."""
    if not connected():
        return None
    try:
        if name == "sp":
            sp = read("sram", SPL, 2)
            return None if sp is None else sp[0] | (sp[1] << 8)
        lo, hi = POINTERS[name]
        return int(gdb.parse_and_eval(f"$r{lo}")) | (int(gdb.parse_and_eval(f"$r{hi}")) << 8)
    except gdb.error:
        return None


def resolve(text, space):
    """(space, address) for a number, a label or a gdb expression. Labels pick their own space."""
    try:
        return space, int(text, 0)
    except ValueError:
        pass
    # A label: `info address` gives its byte address, with SRAM at 0x800000 + address
    # (evaluating &label would give flash labels as word addresses).
    if re.fullmatch(r"[A-Za-z_.$][\w.$]*", text):
        try:
            info = gdb.execute(f"info address {text}", to_string=True)
            m = re.search(r" at (0x[0-9a-fA-F]+)", info)
            if m:
                addr = int(m.group(1), 16)
                if addr >= EEPROM_BASE:
                    raise gdb.GdbError(f"{text} is in EEPROM, which this pane doesn't show")
                if addr >= DATA_BASE:
                    return "sram", addr - DATA_BASE
                return "flash", addr
        except gdb.error:
            pass
    # Anything else, e.g. 0x100+16
    try:
        addr = int(gdb.parse_and_eval(text))
    except gdb.error as e:
        raise gdb.GdbError(f"memory: can't make an address of '{text}': {e}")
    if addr >= DATA_BASE:
        return "sram", addr - DATA_BASE
    return space, addr


class View:
    """What the pane shows. Kept here, not in the pane, so it survives switching layouts."""

    def __init__(self):
        self.space = "sram"
        self.top = SRAM_START     # first address shown (multiple of the row width)
        self.follow = None        # "sp", "x", "y", "z" or None
        self.sram = None          # SRAM at the last stop, to find the bytes that changed
        self.changed = set()
        self.window = None
        gdb.events.stop.connect(self._on_stop)

    def visible(self):
        return self.window is not None and self.window.tui.is_valid()

    def _on_stop(self, _event):
        if not self.visible():
            return
        lo, hi = SPACES["sram"]
        now = read("sram", lo, hi - lo + 1)
        if now is not None and self.sram is not None:
            self.changed = {lo + i for i, (a, b) in enumerate(zip(self.sram, now)) if a != b}
        else:
            self.changed = set()
        self.sram = now
        self.window.render()

    def show(self):
        if self.visible():
            self.window.render()
        else:
            gdb.execute("layout memory")

    def describe(self):
        name = "SRAM" if self.space == "sram" else "Flash"
        if self.follow:
            value = pointer_value(self.follow)
            at = "" if value is None else f" = 0x{value:04X}"
            return f"{name}, following {self.follow.upper()}{at}"
        return f"{name} from 0x{self.top:04X}"


VIEW = View()


class MemoryCommand(gdb.Command):
    """Browse SRAM and flash in the memory pane (layout memory).

memory ADDRESS|LABEL      show memory from there; a label picks SRAM or flash by itself
memory sram|flash [ADDRESS|LABEL]
                          switch to SRAM or flash (optionally at an address)
memory sp                 follow the stack pointer
memory x|y|z              follow a pointer register (in the current space)
memory flash z            follow Z in flash: where lpm reads
memory                    show what the pane is showing

The pane stays in the space you chose last. In SRAM, bytes that changed since the previous
stop are highlighted; the byte a followed pointer points at is shown in reverse.
Scroll with the arrow keys / Page Up / Page Down / mouse wheel once the pane has the focus
(focus avrmem, or click it). Scrolling stops following a pointer."""

    def __init__(self):
        super().__init__("memory", gdb.COMMAND_DATA)

    def invoke(self, arg, from_tty):
        words = arg.split()
        if not words:
            print(VIEW.describe())
            return
        named_space = words.pop(0) if words[0] in SPACES else None
        space = named_space or VIEW.space
        target = " ".join(words)

        if target.lower() == "sp":
            if named_space == "flash":
                raise gdb.GdbError("memory: the stack is in SRAM")
            VIEW.space, VIEW.follow = "sram", "sp"
        elif target.lower() in POINTERS:
            VIEW.space, VIEW.follow = space, target.lower()
        elif target:
            space, addr = resolve(target, space)
            lo, hi = SPACES[space]
            if not lo <= addr <= hi:
                raise gdb.GdbError(f"memory: 0x{addr:X} is outside {space} (0x{lo:X}-0x{hi:X})")
            VIEW.space, VIEW.follow, VIEW.top = space, None, addr
        elif space != VIEW.space:
            # Only a space named: start of RAM / start of flash
            VIEW.space, VIEW.follow = space, None
            VIEW.top = SRAM_START if space == "sram" else 0
        VIEW.show()


MemoryCommand()


class AvrMemWindow:
    def __init__(self, tui):
        self.tui = tui
        self.width = 16           # bytes per row, set by render() from the pane's width
        VIEW.window = self
        VIEW.sram = read("sram", 0, SPACES["sram"][1] + 1)
        VIEW.changed = set()
        gdb.events.memory_changed.connect(self._on_event)
        gdb.events.register_changed.connect(self._on_event)
        self.render()

    def close(self):
        gdb.events.memory_changed.disconnect(self._on_event)
        gdb.events.register_changed.disconnect(self._on_event)
        if VIEW.window is self:
            VIEW.window = None

    def _on_event(self, _event):
        self.render()

    def rows(self):
        return max(self.tui.height - 1, 1)    # one line for the column header

    def clamp(self, top):
        lo, hi = SPACES[VIEW.space]
        last = hi + 1 - self.rows() * self.width
        top = min(top, last) // self.width * self.width
        return max(top, lo)

    def vscroll(self, num):
        """Called by gdb for arrow keys / Page Up / Page Down / the mouse wheel."""
        VIEW.follow = None
        VIEW.top = self.clamp(VIEW.top + num * self.width)
        self.render()

    def render(self):
        if not self.tui.is_valid():
            return
        # 16 bytes per row with text when the pane is wide enough, else 8 or 4
        for self.width in (16, 8, 4):
            if 7 + self.width * 4 <= self.tui.width:
                break
        show_text = 7 + self.width * 4 <= self.tui.width

        mark = pointer_value(VIEW.follow) if VIEW.follow else None
        if mark is not None:
            # Follow the pointer, but only move when it leaves the visible rows
            span = self.rows() * self.width
            if not VIEW.top <= mark < VIEW.top + span:
                VIEW.top = mark - (self.rows() // 3) * self.width
        VIEW.top = self.clamp(VIEW.top)

        self.tui.title = VIEW.describe()
        self.tui.erase()
        if not connected():
            self.tui.write(f"{DIM}Not connected.\nRun: target remote :1234{RESET}")
            return

        count = self.rows() * self.width
        lo, hi = SPACES[VIEW.space]
        count = min(count, hi + 1 - VIEW.top)
        data = read(VIEW.space, VIEW.top, count)
        if data is None:
            self.tui.write(f"{DIM}Can't read {VIEW.space} at 0x{VIEW.top:04X}.{RESET}")
            return

        header = "      " + " ".join(f"{i:02X}" for i in range(self.width))
        lines = [f"{BOLD}{header}{RESET}"]
        changed = VIEW.changed if VIEW.space == "sram" else set()
        for row in range(0, len(data), self.width):
            addr = VIEW.top + row
            cells, text = [], []
            for i, b in enumerate(data[row:row + self.width]):
                a = addr + i
                style = REVERSE if a == mark else (BOLD + GREEN if a in changed else "")
                cells.append(f"{style}{b:02X}{RESET}" if style else f"{b:02X}")
                ch = chr(b) if 0x20 <= b < 0x7F else "."
                text.append(f"{style}{ch}{RESET}" if style else ch)
            line = f"{BOLD}{addr:04X}{RESET}  " + " ".join(cells)
            if show_text:
                line += "  " + "".join(text)
            lines.append(line)
        self.tui.write("\n".join(lines[: max(self.tui.height, 1)]))


gdb.register_window_type("avrmem", AvrMemWindow)

# Layout: source on the left, memory on the right, commands at the bottom.
gdb.execute("tui new-layout memory {-horizontal src 1 avrmem 1} 3 status 0 cmd 1")
