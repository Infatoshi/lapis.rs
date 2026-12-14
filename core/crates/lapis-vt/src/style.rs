use super::StyledRun;
use alacritty_terminal::{
    term::{
        cell::{Cell, Flags},
        color::Colors,
    },
    vte::ansi::{Color, Rgb},
};
// Lapis's original palette, including the first 16 named colors.
const ANSI: [u32; 16] = [
    0x1d1f21, 0xcc6666, 0xb5bd68, 0xf0c674, 0x81a2be, 0xb294bb, 0x8abeb7, 0xc5c8c6, 0x666666,
    0xd54e53, 0xb9ca4a, 0xe7c547, 0x7aa6da, 0xc397d8, 0x70c0b1, 0xeaeaea,
];
fn rgb(v: Rgb) -> u32 {
    u32::from_be_bytes([0, v.r, v.g, v.b])
}
pub fn resolve(value: Color, colors: &Colors) -> u32 {
    let i = match value {
        Color::Spec(v) => return rgb(v),
        Color::Indexed(i) => i as usize,
        Color::Named(n) => n as usize,
    };
    if let Some(v) = colors[i] {
        return rgb(v);
    }
    match i {
        0..16 => ANSI[i],
        16..232 => {
            let cube = [0, 95, 135, 175, 215, 255];
            let n = i - 16;
            u32::from_be_bytes([0, cube[n / 36], cube[n / 6 % 6], cube[n % 6]])
        }
        232..256 => 0x010101 * (8 + (i - 232) as u32 * 10),
        256 => 0xeeeae1,
        257 => 0x1f1e1d,
        _ => 0xffffff,
    }
}
pub fn printable(c: char) -> char {
    if c == '\t' { ' ' } else { c }
}

pub fn run(runs: &mut Vec<StyledRun>, cell: &Cell, colors: &Colors) {
    let f = cell.flags;
    if f.contains(Flags::WIDE_CHAR_SPACER) {
        return;
    }
    let mut fg = resolve(cell.fg, colors);
    let mut bg = resolve(cell.bg, colors);
    if f.contains(Flags::INVERSE) {
        std::mem::swap(&mut fg, &mut bg);
    }
    if f.contains(Flags::HIDDEN) {
        fg = bg;
    }
    let flags = u8::from(f.contains(Flags::BOLD))
        | u8::from(f.contains(Flags::ITALIC)) << 1
        | u8::from(f.intersects(Flags::ALL_UNDERLINES)) << 2
        | u8::from(f.contains(Flags::INVERSE)) << 3
        | u8::from(f.contains(Flags::DIM)) << 4;
    // Preserve the VT cell boundary for fallback glyphs. In particular a ZWJ
    // sequence can occupy one cell in mode 2027, but two separate cells otherwise.
    if !cell.c.is_ascii()
        || cell.zerowidth().is_some()
        || runs.last().is_none_or(|r| {
            r.text.as_bytes().last().is_some_and(|b| !b.is_ascii())
                || (r.fg, r.bg, r.flags) != (fg, bg, flags)
        })
    {
        runs.push(StyledRun {
            text: String::new(),
            fg,
            bg,
            flags,
        });
    }
    let text = &mut runs.last_mut().unwrap().text;
    text.push(printable(cell.c));
    text.extend(cell.zerowidth().unwrap_or_default());
}
