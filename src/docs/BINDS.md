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

nintendo-nes        1  Z / A      2  X / B      Select Backspace / Select    Start  Enter / Start    D-pad  arrows / D-pad
sega-master-system  1  Z / A      2  X / B      Pause  Enter / Start      D-pad  arrows / D-pad

sega-mega-drive    A  A / X    B  Z / A    C  X / B    X  Q / LB    Y  S / Y    Z  W / RB    Mode  Shift / Select
                   Start  Enter / Start    D-pad  arrows / D-pad

capcom-cps1    Turn left  Q / LB        Turn right  1 / LT   (Forgotten Worlds; the other buttons as below)
capcom-cps2    Button 1  A / X          Button 2  S / Y          Button 3  W / RB
capcom-cps3    Button 4  Z / A          Button 5  X / B          Button 6  2 / RT
               Coin  Right Shift / Back          Start  Enter / Start          Joystick  arrows / D-pad
               (Street Fighter names: 1 2 3 are LP MP HP, 4 5 6 are LK MK HK)

snk-neogeo     A  Z / A          B  X / B         C  A / X        D  S / Y
               Coin  Right Shift / Back           Start  Enter / Start          Joystick  arrows / D-pad

file-cbz, file-png, file-jpg, file-webp, file-mp4, file-mkv and file-webm: one table for all of them, `src/libs/controls/controls.zig`, and one file,
`~/.config/frontend/keybinds/media.ini` (the cores export `core_get_keybinds_file`, which makes the frontend use that name instead of the core's). Change a line of the table (or of `media.ini`)
and every image and video core follows. Images: Next page  Right   Previous page  Left   Scroll  Down and Up (held)   Zoom in  W / RB (held)   Zoom out  Q / LB (held)   Move sideways when zoomed  1 2 / LT RT (held).
Video: Right and Left seek 10 s (the same two lines as next and previous page), Pause  Enter / Start, Seek 60 s forward and back  S and A / X and Y. The lines a core does not use do nothing in it
(Scroll, Zoom and Move sideways in video, Pause and Seek 60 s in images). The `.ini` files that the cores had before (`file-png.ini`...) are not read any more.

sony-ps2       Cross  Z / A          Circle  X / B         Square  A / X        Triangle  S / Y
               L1  Q / LB       R1  W / RB         L2  1 / LT        R2  2 / RT
               L3  E / left stick click       R3  D / right stick click       Select  Right Shift / Back        Start  Enter / Start
               D-pad  arrows / D-pad          left stick  gamepad only

sony-ps1       the same table as sony-ps2

nintendo-switch  see below
```

Cores that do not use a bit ignore it: for example the GBA has no X, Y, L2, R2, L3, R3 or stick.

## Switch
`nintendo-switch` (Eden C++) maps the Core API mask in `eden/src/eden_core/glue.cpp` (`eden_set_input`) to Eden's virtual
gamepad: A, B, Select (Minus), Start (Plus), D-pad, R, L, X, Y, L2 (ZL), R2 (ZR), L3, R3 and the left stick. Tested in
Broforce: A advances the menu. The right stick comes through the optional `core_set_stick_right(port, xy)` (X in bits
0-7, Y in bits 8-15, signed) that the frontend calls before every frame when the core exports it. The frontend does not
send the left stick as D-pad bits to a core that exports `core_set_stick_right` (`get_joypad_digital`), otherwise a menu moved two
steps (D-pad and stick at once); the Switch core still drops the bits too, which is redundant now.

## Players
Plan (`INFRASTRUCTURE.md`, "Todo"): the frontend sends up to 16 ports, as RetroArch does, and each core takes what its console
takes. Today only the first is sent.

| Core | Console maximum | Needs in the core |
|---|---|---|
| nintendo-switch | 8 | read more ports |
| sony-ps1, sony-ps2 | 8 | multitap |
| nintendo-super | 8 | multitap |
| sega-mega-drive | 8 | multitap, J-Cart |
| nintendo-64 | 4 | read more ports |
| microsoft-360, sony-ps4 | 4 | read more ports |
| nintendo-nes | 4 | Four Score |
| capcom-cps1, capcom-cps2 | 4 (the games made for it) | read players 3 and 4 |
| capcom-cps3, snk-neogeo, sega-master-system | 2 | nothing |
| nintendo-gba | 1 | nothing |

## Open items
- **Analog stick on the keyboard.** The stick of the N64 and the Switch comes only from the left stick of the gamepad
  (`get_stick`). There is no keyboard bind for it, and the left stick also always acts as the d-pad.
- **Player 2.** `native.zig` calls `set_input(0, ...)` only. The arcade cores already read port 1, nothing sends it,
  and the `.ini` has no section per player.
- **Fixed keys.** Esc, and any future hotkey (savestate, fullscreen), is not in the `.ini`.
- **Missing lines.** If a core adds an action after its `.ini` exists, the action uses the default and the line is not
  added to the file.
