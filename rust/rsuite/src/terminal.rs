//! Emit the small, fixed subset of ANSI used by the reader. Cursor coordinates
//! are zero-based in the UI. The top byte of each packed color marks opacity.
//! No text from a book or filename is interpreted as a terminal command.
fn decimal(out: &mut Vec<u8>, mut n: u32) {
    let mut digits = [0; 10];
    let mut pos = digits.len();
    loop {
        pos -= 1;
        digits[pos] = b'0' + (n % 10) as u8;
        n /= 10;
        if n == 0 {
            break;
        }
    }
    out.extend_from_slice(&digits[pos..]);
}
pub fn move_to(out: &mut Vec<u8>, x: u16, y: u16) {
    out.extend_from_slice(b"\x1b[");
    decimal(out, u32::from(y) + 1);
    out.push(b';');
    decimal(out, u32::from(x) + 1);
    out.push(b'H');
}

/// Reset and apply a complete style in one SGR sequence. The low four bits
/// select bold, italic, underline and reverse, respectively.
pub fn style(out: &mut Vec<u8>, fg: u32, bg: u32, flags: u8) {
    out.extend_from_slice(b"\x1b[0");
    for (color, code) in [(fg, b";38;2"), (bg, b";48;2")] {
        if color >> 24 != 0 {
            out.extend_from_slice(code);
            for shift in [16, 8, 0] {
                out.push(b';');
                decimal(out, (color >> shift) & 255);
            }
        }
    }
    for (i, n) in b"1347".iter().enumerate() {
        if flags & (1 << i) != 0 {
            out.extend_from_slice(&[b';', *n]);
        }
    }
    out.push(b'm');
}
