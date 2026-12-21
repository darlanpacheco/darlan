pub const file: [*:0]const u8 = "media";

pub const keybinds: [*:0]const u8 =
    "NEXT-PAGE RIGHT\n" ++
    "PREVIOUS-PAGE LEFT\n" ++
    "SCROLL-DOWN DOWN\n" ++
    "SCROLL-UP UP\n" ++
    "ZOOM-IN R\n" ++
    "ZOOM-OUT L\n" ++
    "SCROLL-RIGHT R2\n" ++
    "SCROLL-LEFT L2\n" ++
    "PAUSE START\n" ++
    "SEEK-FORWARD-LONG X\n" ++
    "SEEK-BACK-LONG Y\n";

pub const button_start: u32 = 1 << 3;
pub const button_right: u32 = 1 << 4;
pub const button_left: u32 = 1 << 5;
pub const button_up: u32 = 1 << 6;
pub const button_down: u32 = 1 << 7;
pub const button_r: u32 = 1 << 8;
pub const button_l: u32 = 1 << 9;
pub const button_x: u32 = 1 << 10;
pub const button_y: u32 = 1 << 11;
pub const button_l2: u32 = 1 << 12;
pub const button_r2: u32 = 1 << 13;
