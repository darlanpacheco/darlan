## How I write code
In any language. One rule per line, then an example from my own projects.

## One of each
- **Never write the same thing twice.** A function that repeats moves to a shared module. `module_global`, `module_ui`.
- **One rule, one place.** `usage_color(pct)` alone decides green, yellow and red for every bar and number.
- **One library, one copy.** `zlib-ng`, `fmt` and `zstd` exist once and every core uses them.
- **Reuse before creating.** Search for what exists, adapt it, and only then write something new.

## Modules
- **Reusable first.** A module serves any project; one that serves only one is a rare exception.
- **Self-sufficient.** Its settings and data live inside it. `module_throw.config`.
- **The caller brings what is specific.** As settings or hooks: `module_throw.start(settings)` overrides only what it needs.
- **No unneeded dependency.** `dterm` takes a library for the window and the fonts, and writes the rest.
- **Few files and folders.** Related tools become one: seven scripts became `dport` and `dgame`.

## Simple
- **The obvious way.** No language trick where plain code does the job (in Zig: no `anytype`; `comptime` and `inline` only where they make it faster).
- **Small functions, one job.** `module_throw.launch`, `.point` and `.velocity_at` are three functions.
- **Return early.** `if reach.Magnitude == 0 then return shoulder, velocity end`.
- **Numbers have names.** `speed = 85`, `height = 2.2` in a `config` table, not loose in the code.
- **No comments.** The name and the code say it; the why goes to the docs.

## Names
- **`snake_case`** for variables, functions, files and folders.
- **Full words.** `delta_time`, `slots_maximum`, `replicated_storage_service`.
- **`module_` marks shared code.** `module_cli`, `module_files`, `module_looks`.

## Same everywhere
- **One command line.** Every program reads its flags with `module_cli`: `-i` is always the input.
- **JSON** for settings and data.
- **One look.** UI sizes and colors come from one module, never typed in a screen.

## Trust
- **A checker, not memory.** A rule that matters is checked by a program.
- **Say what was checked.** A check prints what it analyzed and never passes in silence.
- **All errors at once.** `build_catalog` lists every problem and writes nothing.
- **Never invent.** A missing fact is asked for or said to be missing.
