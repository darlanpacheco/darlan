## How input reaches a core
The frontend reads the keyboard and the first gamepad (GLFW gamepad layout, the names below are the Xbox ones) and
sends one player, port 0, to the core as the button mask of the Core API in `INFRASTRUCTURE.md`. A core only decides
what each bit of the mask does. Port 1 exists in some cores but the frontend never sends it. Esc closes the frontend
in every core and is not configurable.

## Configuring
Each core exports `core_get_keybinds`, one line per action: the action name and the libretro button it reads (for
example `COIN SELECT`, `NEXT-PAGE RIGHT`, `C-UP X`). The first time a core runs the frontend creates
`~/.config/frontend/keybinds/<core>.ini` with one `ACTION = KEY` line and one `PAD-ACTION = BUTTON` line per action,
filled with the defaults below, and reads it on every run. `NONE` unbinds. Keys are a letter, a digit, an arrow or
`ENTER SPACE TAB BACKSPACE LEFT-SHIFT RIGHT-SHIFT LEFT-CONTROL RIGHT-CONTROL LEFT-ALT RIGHT-ALT`; pad buttons are
`A B X Y LB RB BACK START UP DOWN LEFT RIGHT L3 R3 LT RT`. A core without `core_get_keybinds` (libretro) gets the 16
libretro buttons. Defaults, by libretro button:

```
keyboard       gamepad                  mask bit
Z              A (bottom)               1   B / south
X              B (right)                0   A / east
A              X (left)                 11  Y / west
S              Y (top)                  10  X / north
Right Shift    Back                     2   select
Enter          Start                    3   start
Arrows         D-pad                    4-7 right, left, up, down
               left stick past 50%      the same d-pad bits
Q              left bumper              9   L
W              right bumper             8   R
1              left trigger             12  L2
2              right trigger            13  R2
E              left stick click         14  L3
D              right stick click        15  R3
-              left stick, analog       16-31 stick X and Y (signed 8 bits)
```

## Cores
Each row is what the core does with the mask. Keys and gamepad buttons are the defaults from the table above.

```
nintendo-gba   A  X / B          B  Z / A         Select  Right Shift / Back     Start  Enter / Start
               L  Q / LB         R  W / RB        D-pad   arrows / D-pad

nintendo-super A  X / B          B  Z / A         X  S / Y        Y  A / X
               L  Q / LB         R  W / RB        Select  Right Shift / Back     Start  Enter / Start
               D-pad  arrows / D-pad

nintendo-64    A  X / B          B  Z / A         Start  Enter / Start           D-pad  arrows / D-pad
               Z  1 / LT         L  Q / LB        R  W / RB
               C-up  S / Y       C-left  A / X    C-right  2 / RT       C-down  D / right stick click
               analog stick  left stick (gamepad only)

capcom-cps2    Button 1  A / X          Button 2  S / Y          Button 3  W / RB
capcom-cps3    Button 4  Z / A          Button 5  X / B          Button 6  2 / RT
               Coin  Right Shift / Back          Start  Enter / Start          Joystick  arrows / D-pad
               (Street Fighter names: 1 2 3 are LP MP HP, 4 5 6 are LK MK HK)

snk-neogeo     A  Z / A          B  X / B         C  A / X        D  S / Y
               Coin  Right Shift / Back           Start  Enter / Start          Joystick  arrows / D-pad

file-cbz       Next page  Right          Previous page  Left          Scroll  Down and Up (held)
               Zoom in  W / RB (held)          Zoom out  Q / LB (held)          Move sideways when zoomed  1 2 / LT RT (held)

nintendo-switch  see below
```

Cores that do not use a bit ignore it: for example the GBA has no X, Y, L2, R2, L3, R3 or stick.

## Switch
`nintendo-switch/hid.zig` converts the mask to the Switch's buttons with a table that is in the libretro order
(B, Y, Select, Start, Up, Down, Left, Right, A, X, L, R, L2, R2, L3, R3), but the frontend sends the Core API order
(A, B, Select, Start, Right, Left, Up, Down, R, L, X, Y, L2, R2, L3, R3). Read from the code, not tested in a game:
the two disagree, so with the current frontend the game sees

```
pressed on the frontend   game receives
D-pad right               Up                 D-pad left    Down
D-pad up                  Left               D-pad down    Right
B / south (Z, A)          Y                  A / east (X, B)    B
Y / west (A, X)           R                  X / north (S, Y)   L
L (Q, LB)                 X                  R (W, RB)          A
Start, Select, L2, R2, L3, R3 and the left stick arrive right
```
This is a mismatch to fix in `hid.zig` (index the table with the Core API order). It is not fixed yet.

## Open items
- **Switch buttons.** The mismatch above in `hid.zig`. Not fixed, not tested in a game.
- **Analog stick on the keyboard.** The stick of the N64 and the Switch comes only from the left stick of the gamepad
  (`get_stick`). There is no keyboard bind for it, and the left stick also always acts as the d-pad.
- **Player 2.** `native.zig` calls `set_input(0, ...)` only. The arcade cores already read port 1, nothing sends it,
  and the `.ini` has no section per player.
- **Fixed keys.** Esc, and any future hotkey (savestate, fullscreen), is not in the `.ini`.
- **Missing lines.** If a core adds an action after its `.ini` exists, the action uses the default and the line is not
  added to the file.
- **System folder.** BIOS and system files stay in `~/.local/share/frontend/system`, while saves, options and keybinds
  are in `~/.config/frontend`.
