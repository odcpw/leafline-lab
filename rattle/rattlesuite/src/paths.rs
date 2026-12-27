//! EPUB paths refer only to members of the currently open archive. Decode
//! percent escapes *before* checking traversal, authorities and schemes.
fn digit(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn decode(s: &str) -> Option<String> {
    if s.len() > 12288 {
        return None;
    }
    let mut out = Vec::new();
    let b = s.as_bytes();
    let mut i = 0;
    while i < b.len() {
        let mut c = b[i];
        if c == b'%' {
            if i + 2 >= b.len() {
                return None;
            }
            c = digit(b[i + 1])? * 16 + digit(b[i + 2])?;
            i += 2;
        }
        if c < 32 || c == 127 {
            return None;
        }
        out.push(c);
        i += 1;
    }
    String::from_utf8(out).ok()
}

pub fn fragment(href: &str) -> String {
    match href.split_once('#') {
        Some((_, frag)) => decode(frag).unwrap_or_default(),
        None => String::new(),
    }
}

pub fn resolve(base: &str, href: &str) -> Option<String> {
    let (path, frag) = href.split_once('#').unwrap_or((href, ""));
    decode(frag)?;
    let path = decode(path)?;
    if path.contains(':') || path.starts_with('/') || path.contains('\\') || base.len() > 4096 {
        return None;
    }
    let mut parts: Vec<&str> = base.split('/').collect();
    if !path.is_empty() {
        parts.pop();
        for piece in path.split('/') {
            match piece {
                "" | "." => (),
                ".." => {
                    parts.pop()?;
                }
                _ => parts.push(piece),
            }
        }
    }
    let normalized = parts.join("/");
    if normalized.is_empty() || normalized.len() > 4096 {
        None
    } else {
        Some(normalized)
    }
}
