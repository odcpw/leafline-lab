//! Fixed-width fallback for single-line SVG text. The glyphs below are drawn
//! on a five-column grid, most significant bit on the left. No font lookup.
use super::{Image, Paint, View, attr, length, path, position};

pub(super) struct Label {
    x: f64,
    y: f64,
    content: String,
}

impl Label {
    pub fn new(view: &View, attrs: &[(String, String)]) -> Option<Label> {
        let x = position(attr(attrs, "x"), view.width)? + length(attr(attrs, "dx"), 0.0)?;
        let y = position(attr(attrs, "y"), view.height)? + length(attr(attrs, "dy"), 0.0)?;
        Some(Label { x, y, content: String::new() })
    }

    pub fn append(&mut self, data: &str) -> Option<()> {
        if self.content.len() + data.len() > 4096 {
            return None;
        }
        self.content.push_str(data);
        Some(())
    }

    pub fn draw(&self, canvas: &mut Image, view: &View, paint: Paint, budget: &mut usize) -> Option<()> {
        let mut chars = Vec::new();
        for word in self.content.split_whitespace() {
            if !chars.is_empty() {
                chars.push(' ');
            }
            for c in word.chars() {
                chars.push(c);
            }
        }
        if chars.len() > 1024 {
            return None;
        }
        let dx = paint.size * view.sx / 10.0;
        let dy = paint.size * view.sy / 10.0;
        let mut x = view.x + self.x * view.sx - paint.anchor * chars.len() as f64 * 6.0 * dx;
        let baseline = view.y + self.y * view.sy;
        let mut edges = Vec::new();
        for c in chars {
            let rows = glyph(c);
            let drop = match c {
                'g' | 'j' | 'p' | 'q' | 'y' | ',' | ';' => 1.0,
                _ => 0.0,
            };
            // One pair of edges per contiguous run. All glyphs share the
            // same scanline coverage and work budget as ordinary paths.
            for row in 0..7 {
                let top = baseline + (row as f64 + drop - 7.0) * dy;
                let mut col = 0usize;
                while col < 5 {
                    if rows[row] & (16u8 >> col) == 0 {
                        col += 1;
                        continue;
                    }
                    let left = x + col as f64 * dx;
                    col += 1;
                    while col < 5 && rows[row] & (16u8 >> col) != 0 {
                        col += 1;
                    }
                    let right = x + col as f64 * dx;
                    edges.push(((left, top), (left, top + dy)));
                    edges.push(((right, top + dy), (right, top)));
                }
            }
            x += 6.0 * dx;
        }
        path::fill(canvas, &edges, paint, budget)
    }
}

fn glyph(c: char) -> [u8; 7] {
    match c {
        'A' | 'Α' => [14, 17, 17, 31, 17, 17, 17],
        'B' | 'Β' => [30, 17, 17, 30, 17, 17, 30],
        'C' => [14, 17, 16, 16, 16, 17, 14],
        'D' => [28, 18, 17, 17, 17, 18, 28],
        'E' | 'Ε' => [31, 16, 16, 30, 16, 16, 31],
        'F' => [31, 16, 16, 30, 16, 16, 16],
        'G' => [14, 17, 16, 23, 17, 17, 15],
        'H' | 'Η' => [17, 17, 17, 31, 17, 17, 17],
        'I' | 'Ι' => [14, 4, 4, 4, 4, 4, 14],
        'J' => [7, 2, 2, 2, 2, 18, 12],
        'K' | 'Κ' => [17, 18, 20, 24, 20, 18, 17],
        'L' => [16, 16, 16, 16, 16, 16, 31],
        'M' | 'Μ' => [17, 27, 21, 21, 17, 17, 17],
        'N' | 'Ν' => [17, 25, 25, 21, 19, 19, 17],
        'O' | 'Ο' => [14, 17, 17, 17, 17, 17, 14],
        'P' | 'Ρ' => [30, 17, 17, 30, 16, 16, 16],
        'Q' => [14, 17, 17, 17, 21, 18, 13],
        'R' => [30, 17, 17, 30, 20, 18, 17],
        'S' => [15, 16, 16, 14, 1, 1, 30],
        'T' | 'Τ' => [31, 4, 4, 4, 4, 4, 4],
        'U' => [17, 17, 17, 17, 17, 17, 14],
        'V' => [17, 17, 17, 17, 17, 10, 4],
        'W' => [17, 17, 17, 21, 21, 27, 17],
        'X' | 'Χ' => [17, 17, 10, 4, 10, 17, 17],
        'Y' | 'Υ' => [17, 17, 10, 4, 4, 4, 4],
        'Z' | 'Ζ' => [31, 1, 2, 4, 8, 16, 31],
        'Γ' => [31, 16, 16, 16, 16, 16, 16],
        'Δ' => [4, 4, 10, 10, 17, 17, 31],
        'Θ' => [14, 17, 17, 31, 17, 17, 14],
        'Λ' => [4, 10, 17, 17, 17, 17, 17],
        'Ξ' => [31, 0, 0, 14, 0, 0, 31],
        'Π' => [31, 17, 17, 17, 17, 17, 17],
        'Σ' => [31, 16, 8, 4, 8, 16, 31],
        'Φ' => [4, 14, 21, 21, 21, 14, 4],
        'Ψ' => [21, 21, 21, 14, 4, 4, 4],
        'Ω' => [14, 17, 17, 17, 17, 10, 27],
        'a' => [0, 0, 14, 1, 15, 17, 15],
        'b' => [16, 16, 30, 17, 17, 17, 30],
        'c' => [0, 0, 15, 16, 16, 16, 15],
        'd' => [1, 1, 15, 17, 17, 17, 15],
        'e' => [0, 0, 14, 17, 31, 16, 15],
        'f' => [6, 9, 8, 28, 8, 8, 8],
        'g' => [0, 15, 17, 17, 15, 1, 14],
        'h' => [16, 16, 30, 17, 17, 17, 17],
        'i' => [4, 0, 12, 4, 4, 4, 14],
        'j' => [2, 0, 6, 2, 2, 18, 12],
        'k' => [16, 16, 18, 20, 24, 20, 18],
        'l' => [12, 4, 4, 4, 4, 4, 14],
        'm' => [0, 0, 26, 21, 21, 21, 21],
        'n' => [0, 0, 30, 17, 17, 17, 17],
        'o' => [0, 0, 14, 17, 17, 17, 14],
        'p' => [0, 30, 17, 17, 30, 16, 16],
        'q' => [0, 15, 17, 17, 15, 1, 1],
        'r' => [0, 0, 23, 24, 16, 16, 16],
        's' => [0, 0, 15, 16, 14, 1, 30],
        't' => [0, 8, 28, 8, 8, 9, 6],
        'u' => [0, 0, 17, 17, 17, 19, 13],
        'v' => [0, 0, 17, 17, 17, 10, 4],
        'w' => [0, 0, 17, 17, 21, 21, 10],
        'x' => [0, 0, 17, 10, 4, 10, 17],
        'y' => [0, 17, 17, 17, 15, 1, 14],
        'z' => [0, 0, 31, 2, 4, 8, 31],
        '0' => [14, 17, 19, 21, 25, 17, 14],
        '1' => [4, 12, 4, 4, 4, 4, 14],
        '2' => [14, 17, 1, 2, 4, 8, 31],
        '3' => [30, 1, 1, 14, 1, 1, 30],
        '4' => [2, 6, 10, 18, 31, 2, 2],
        '5' => [31, 16, 16, 30, 1, 1, 30],
        '6' => [14, 16, 16, 30, 17, 17, 14],
        '7' => [31, 1, 2, 4, 8, 8, 8],
        '8' => [14, 17, 17, 14, 17, 17, 14],
        '9' => [14, 17, 17, 15, 1, 1, 14],
        '.' => [0, 0, 0, 0, 0, 6, 6],
        ',' => [0, 0, 0, 0, 6, 6, 4],
        ':' => [0, 6, 6, 0, 6, 6, 0],
        ';' => [0, 6, 6, 0, 6, 6, 4],
        '-' | '–' => [0, 0, 0, 31, 0, 0, 0],
        '+' => [0, 4, 4, 31, 4, 4, 0],
        '!' => [4, 4, 4, 4, 4, 0, 4],
        '?' => [14, 17, 1, 2, 4, 0, 4],
        '&' => [12, 18, 20, 8, 21, 18, 13],
        '/' => [1, 1, 2, 4, 8, 16, 16],
        '(' => [2, 4, 8, 8, 8, 4, 2],
        ')' => [8, 4, 2, 2, 2, 4, 8],
        ' ' => [0; 7],
        _ => [31, 17, 17, 17, 17, 17, 31],
    }
}
