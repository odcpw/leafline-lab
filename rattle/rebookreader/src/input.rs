//! Decode the key sequences emitted by a private raw PTY or a terminal launcher.
//! A bracketed paste is always data: it cannot turn into navigation commands.
#[derive(Default)]
pub struct Input {
    pending: Vec<u8>,
    paste: bool,
    pasted: String,
}

pub enum Key {
    Named(String),
    Paste(String),
}

fn sequence(s: &[u8]) -> &'static str {
    match s {
        b"[A" | b"OA" => "Up",
        b"[B" | b"OB" => "Down",
        b"[C" | b"OC" => "Right",
        b"[D" | b"OD" => "Left",
        b"[H" | b"OH" | b"[1~" => "Home",
        b"[F" | b"OF" | b"[4~" => "End",
        b"[Z" => "BackTab",
        b"[3~" => "Delete",
        b"[5~" => "PgUp",
        b"[6~" => "PgDn",
        b"OP" | b"[11~" => "F1",
        b"[21;2~" => "Ctrl+K",
        _ => "",
    }
}

impl Input {
    pub fn feed(&mut self, bytes: &[u8]) -> Vec<Key> {
        self.pending.extend_from_slice(bytes);
        let mut out = Vec::new();
        let b = &self.pending;
        let mut i = 0;
        while i < b.len() {
            let c = b[i];
            if c == 27 {
                if i + 1 == b.len() && self.paste {
                    break;
                }
                if i + 1 < b.len() && (b[i + 1] == b'[' || b[i + 1] == b'O') {
                    let mut j = i + 2;
                    while j < b.len() && j < i + 64 && !(64..=126).contains(&b[j]) {
                        j += 1;
                    }
                    if j == b.len() && j < i + 64 {
                        break;
                    }
                    if j >= i + 64 {
                        i = j;
                        continue;
                    }
                    let seq = &b[i + 1..=j];
                    if seq == b"[200~" {
                        self.paste = true;
                        self.pasted.clear();
                    } else if seq == b"[201~" && self.paste {
                        self.paste = false;
                        out.push(Key::Paste(self.pasted.clone()));
                        self.pasted.clear();
                    } else if !self.paste {
                        let name = sequence(seq);
                        if !name.is_empty() {
                            out.push(Key::Named(name.to_string()));
                        }
                    }
                    i = j + 1;
                    continue;
                }
                if !self.paste {
                    out.push(Key::Named("Esc".to_string()));
                }
                i += 1;
                continue;
            }
            if c < 32 || c == 127 {
                if self.paste {
                    if self.pasted.len() < 4096 && (c == 9 || c == 10 || c == 13) {
                        self.pasted.push(' ');
                    }
                } else {
                    let name = match c {
                        3 => "Ctrl+C",
                        6 => "Ctrl+F",
                        8 | 127 => "Backspace",
                        9 => "Tab",
                        10 | 13 => "Enter",
                        11 => "Ctrl+K",
                        12 => "Ctrl+L",
                        17 => "Ctrl+Q",
                        20 => "Ctrl+T",
                        21 => "Ctrl+U",
                        _ => "",
                    };
                    if !name.is_empty() {
                        out.push(Key::Named(name.to_string()));
                    }
                }
                i += 1;
                continue;
            }
            let length = match c {
                0..=127 => 1,
                194..=223 => 2,
                224..=239 => 3,
                240..=244 => 4,
                _ => {
                    i += 1;
                    continue;
                }
            };
            if i + length > b.len() {
                break;
            }
            let Ok(s) = std::str::from_utf8(&b[i..i + length]) else {
                i += 1;
                continue;
            };
            if !s.chars().any(|ch| ch.is_control()) {
                if self.paste {
                    if self.pasted.len() + length <= 4096 {
                        self.pasted.push_str(s);
                    }
                } else {
                    out.push(Key::Named(s.to_string()));
                }
            }
            i += length;
        }
        self.pending = b[i..].to_vec();
        out
    }
}
