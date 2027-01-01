#!/usr/bin/env python3
"""Modal input for any program: a normal mode that navigates, an insert mode that types and, where asked, a visual mode
that selects.

    import module_modal

    vim = module_modal.Modal(allow=("up", "down"), commands=("dd", " f"))
    event = vim.feed(key)                       # key comes from module_ui.Canvas.key()

    if event is None:                           # waiting for the rest of a command (" " of " f")
        ...
    elif event.kind == "move":                  # event.value: a module_ui.NAV name; event.count: times (55 then down = 55)
    elif event.kind == "mode":                  # event.value: "normal", "insert" or "visual" (already switched)
    elif event.kind == "text":                  # insert mode, a printable character to type
    elif event.kind == "command":               # event.value: the line typed after ":" ("q", "wq"); quit: in module_modal.QUIT
    elif event.kind == "key":                   # anything else: "x", "enter", "esc", or a whole command ("dd", " f")

Navigation is not defined here: it comes from `module_ui.NAV`, through `module_ui.Navigator`, so every program that
uses this module moves with the same keys as the rest of the project.

Normal mode: letters navigate (and are never typed). Digits before a move or command are a count:
              `55` then the down arrow is a "down" event with count 55 (`counts=False` turns this off, for a program
              that uses the digits for something else). `insert_keys` enter insert mode. `commands` are
              the multi-key commands of the program: the module waits for the whole sequence and returns it as a
              single "key" event. `tap_insert` is a key that enters insert mode when it is tapped alone, but still
              starts commands ("space" in the editor): ask `wait` for the timeout and call `timeout()` when it expires.
              `vim.draw(c, y, x_end)` shows the count being typed ("55") by itself, wherever the program
              says: at the end of the bottom border of its window (`c.box()` returns that column).
Visual mode:  only for a program that gives its keys (`visual=("v", "V")`). Moves and counts work like in normal mode
              and every other key is a "key" event (no multi-key commands). `vim.kind` says which key opened it; the
              same key or Esc leaves, the other one switches. ":" starts with the range of the selection ("'<,'>"),
              and a search stays in visual mode.
Command line: `:` in normal mode, Enter runs it, Esc cancels, Ctrl-P / Ctrl-N recall older ones. It is how every
              program quits (`:q`). A program with `lines=":/?"` also gets "search" events (count: 1 or -1).
Insert mode:  letters type; only Ctrl-P / Ctrl-N (and a d-pad) still navigate; Esc goes back to normal.
"""

from collections import namedtuple

import module_ui

NORMAL, INSERT, VISUAL, COMMAND = "normal", "insert", "visual", "command"
RANGE = "'<,'>"  # the command line range of the selection
QUIT = ("q", "q!", "qa", "qa!")  # the command lines that quit, in every program

Event = namedtuple("Event", "kind value count", defaults=(1,))


class Modal:
    def __init__(self, mode=NORMAL, insert_keys=("a",), allow=None, commands=(), tap_insert=None, tap_wait=400, counts=True, lines=":", visual=()):
        """
        mode:        starting mode.
        insert_keys: keys that enter insert mode from normal mode (the default avoids the navigation keys).
        allow:       names of the moves this program has (None = every one in module_ui.NAV). A move that is
                     not allowed is not swallowed: it reaches the program as a plain "key" event.
        commands:    multi-key commands of the program ("dd", " f").
        tap_insert:  a key that enters insert mode if nothing follows it within `tap_wait` ms.
        counts:      digits typed in normal mode are a repeat count for the next move or command.
        lines:       keys that open a typed line: ":" (a "command" event), "/" and "?" (a "search" event).
        visual:      keys that enter visual mode from normal mode (none: the program has no selection).
        """
        self.lines = lines
        self.visual = tuple(visual)
        self.kind = None  # the visual key in use
        self.back = NORMAL  # the mode a typed line was opened from
        self.prefix = ":"
        self.history = {}  # prefix -> lines typed before
        self.recall = None  # (position in the history, what was typed) while walking it
        self.mode = mode
        self.insert_keys = tuple(insert_keys)
        self.allow = None if allow is None else frozenset(allow)
        self.tap_insert, self.tap_wait = tap_insert, tap_wait
        self.pending = ""
        self.line = module_ui.Input()  # what is typed after ":"
        self.counts = counts
        self.digits = ""  # the count being typed
        self.prefixes = {c[:i] for c in commands for i in range(1, len(c))}
        if tap_insert:
            self.prefixes.add(tap_insert)

    @property
    def label(self):
        """Mode text for a status line: "-- INSERT --", "-- VISUAL --", "-- VISUAL LINE --" (the second visual
        key), nothing in normal."""
        if self.mode == VISUAL:
            return "-- VISUAL LINE --" if self.kind == self.visual[-1] != self.visual[0] else "-- VISUAL --"
        return "-- INSERT --" if self.mode == INSERT else ""

    @property
    def command_line(self):
        """":wq" while a command is being typed, else "". For a program that shows it in its own status line."""
        return self.prefix + self.line.text if self.mode == COMMAND else ""

    @property
    def wait(self):
        """Timeout (ms) to give module_ui.Canvas.key() right now: None means wait forever."""
        waiting = self.mode == NORMAL and self.tap_insert and self.pending.startswith(self.tap_insert)
        return self.tap_wait if waiting else None

    @property
    def width(self):
        """Columns `draw` takes (0 when there is nothing to show): give it to `c.box(reserve=...)`."""
        text = self.typing
        return len(text) + 3 if text else 0

    @property
    def typing(self):
        """What is being typed outside of insert mode: a command line or a count."""
        return self.command_line + "_" if self.mode == COMMAND else self.digits

    def draw(self, c, y, x_end):
        """Show the command (":q") or the count ("55") being typed, ending just before column `x_end` on row `y`.
        Returns the column it starts at (`x_end` itself when there is nothing)."""
        if not self.typing:
            return x_end
        text = f" {self.typing} "
        x = x_end - len(text) - 1
        c.put(y, x, text, module_ui.style("window_text"))
        return x

    def set_mode(self, mode):
        self.mode = mode
        self.pending = ""
        self.digits = ""

    def timeout(self):
        """Call when module_ui.Canvas.key(self.wait) returned None."""
        tapped = self.tap_insert and self.pending == self.tap_insert
        self.pending = ""
        self.digits = ""
        if tapped:
            self.set_mode(INSERT)
            return Event("mode", INSERT)
        return None

    def feed(self, key):
        if self.mode == COMMAND:
            return self.feed_command(key)
        return self.feed_insert(key) if self.mode == INSERT else self.feed_normal(key)

    def feed_command(self, key):
        if key == "enter":
            text = self.line.text
            self.set_mode(self.back if self.prefix != ":" else NORMAL)
            if text:
                past = self.history.setdefault(self.prefix, [])
                if text in past:
                    past.remove(text)
                past.append(text)
            if self.prefix == ":":
                return Event("command", text.strip()) if text.strip() else None
            return Event("search", text, 1 if self.prefix == "/" else -1)  # count: the direction
        if key == "esc" or (key == "backspace" and not self.line.text):
            self.set_mode(self.back)
        elif module_ui.Navigator.step(module_ui.Navigator.lookup(key) if len(key) > 1 else None):
            self.walk_history(module_ui.Navigator.step(module_ui.Navigator.lookup(key)))
        else:
            self.recall = None
            self.line.handle(key)
        return None

    def walk_history(self, step):
        """Older / newer lines that start with what was typed, like Vim."""
        past = self.history.get(self.prefix, [])
        at, typed = self.recall or (len(past), self.line.text)
        i = at + step
        while 0 <= i < len(past) and not past[i].startswith(typed):
            i += step
        if 0 <= i < len(past):
            self.recall, self.line.text = (i, typed), past[i]
        elif step > 0:
            self.recall, self.line.text = None, typed

    def moves(self, action):
        return action is not None and (self.allow is None or action in self.allow)

    def feed_normal(self, key):
        if not self.pending and len(key) == 1 and key in self.lines:
            self.back = self.mode
            self.set_mode(COMMAND)
            self.line, self.prefix, self.recall = module_ui.Input(), key, None
            if self.back == VISUAL and key == ":":
                for c in RANGE:
                    self.line.handle(c)
            return None
        visual = self.mode == VISUAL
        if not self.pending and key in self.visual:
            leave = visual and key == self.kind
            self.set_mode(NORMAL if leave else VISUAL)
            self.kind = None if leave else key
            return Event("mode", self.mode)
        if visual and key == "esc":
            self.set_mode(NORMAL)
            return Event("mode", NORMAL)
        if not visual and not self.pending and key in self.insert_keys:
            self.set_mode(INSERT)
            return Event("mode", INSERT)
        if self.counts and not self.pending and key.isdigit() and len(key) == 1 and (key != "0" or self.digits):
            self.digits = (self.digits + key)[:6]
            return None
        seq = self.pending + key
        if not visual and seq in self.prefixes:
            self.pending = seq
            return None
        self.pending = ""
        count, self.digits = int(self.digits or 1), ""
        action = module_ui.Navigator.lookup(seq)
        if self.moves(action):
            return Event("move", action, count)
        return Event("key", seq, count)

    def feed_insert(self, key):
        if key == "esc":
            self.set_mode(NORMAL)
            return Event("mode", NORMAL)
        action = module_ui.Navigator.lookup(key) if len(key) > 1 else None
        if self.moves(action):
            return Event("move", action)
        if len(key) == 1 and key.isprintable():
            return Event("text", key)
        return Event("key", key)


def demo(c):
    """Try it: `python3 module_modal.py`. Move with the navigation keys, press a to type, Esc to go back, :q to quit."""
    vim = Modal(allow=("up", "down", "left", "right"))
    y = x = 0
    typed, last = "", None
    while True:
        h, w = c.size()
        c.clear()
        c.put(0, 0, f"{vim.mode.upper()}  last: {last}  typed: {typed}", module_ui.style("bold"))
        c.put(2 + y, 2 + x, "█")
        vim.draw(c, h - 1, w)
        moves = module_ui.nav_hint("up", "down", "left", "right")
        c.put(h - 1, 0, f"a insert  Esc normal  {moves} move  :q quit", module_ui.style("dim"))
        c.refresh()
        event = vim.feed(c.key())
        last = event
        if event is None:
            continue
        if event.kind == "move":
            dy, dx = {"up": (-1, 0), "down": (1, 0), "left": (0, -1), "right": (0, 1)}.get(event.value, (0, 0))
            y, x = max(0, min(y + dy, 10)), max(0, min(x + dx, 30))
        elif event.kind == "text":
            typed += event.value
        elif event.kind == "key" and event.value == "backspace":
            typed = typed[:-1]
        elif event.kind == "command" and event.value in QUIT:
            return


if __name__ == "__main__":
    module_ui.run(demo)
