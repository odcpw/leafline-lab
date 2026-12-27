//! The three encodings used inside Leafline. There is deliberately no URL
//! normalization here. In particular, a plus sign in an EPUB path is literal.
use std::borrow::Cow;

fn hex(byte: u8) -> Option<u8> {
    match byte {
        b'0'..=b'9' => Some(byte - b'0'),
        b'a'..=b'f' => Some(byte - b'a' + 10),
        b'A'..=b'F' => Some(byte - b'A' + 10),
        _ => None,
    }
}

/// Decode an image data URI or an EPUB resource name. Leave malformed escapes intact.
pub fn decode_bytes(input: &str) -> Vec<u8> {
    let mut output = Vec::with_capacity(input.len());
    let mut data = input.as_bytes();
    while let Some((&byte, rest)) = data.split_first() {
        if byte == b'%'
            && let [hi, lo, tail @ ..] = rest
            && let (Some(a), Some(b)) = (hex(*hi), hex(*lo))
        {
            output.push((a << 4) | b);
            data = tail;
        } else {
            output.push(byte);
            data = rest;
        }
    }
    output
}

/// Borrow plain hrefs. Reject escapes that would produce an invalid UTF-8 path.
pub fn decode_uri(input: &str) -> Option<Cow<'_, str>> {
    if input.contains('%') {
        String::from_utf8(decode_bytes(input)).ok().map(Cow::Owned)
    } else {
        Some(Cow::Borrowed(input))
    }
}

/// Only alphanumeric ASCII bytes are safe in a lookup word.
pub fn encode_word(input: &str) -> String {
    const DIGITS: &[u8; 16] = b"0123456789ABCDEF";
    let mut output = String::with_capacity(input.len());
    for b in input.bytes() {
        if b.is_ascii_alphanumeric() {
            output.push(char::from(b));
        } else {
            output.push('%');
            output.push(char::from(DIGITS[usize::from(b >> 4)]));
            output.push(char::from(DIGITS[usize::from(b & 15)]));
        }
    }
    output
}

const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const SEXTET: [u8; 256] = {
    let mut table = [u8::MAX; 256];
    let mut i = 0;
    while i < ALPHABET.len() {
        table[ALPHABET[i] as usize] = i as u8;
        i += 1;
    }
    table
};

/// Standard padded base64 for the terminal's inline graphics protocol.
pub fn encode_png(data: &[u8]) -> String {
    let mut output = String::with_capacity(data.len().div_ceil(3) * 4);
    let digit = |x: u8| char::from(ALPHABET[usize::from(x & 63)]);
    let (chunks, tail) = data.as_chunks::<3>();
    for &[a, b, c] in chunks {
        output.push(digit(a >> 2));
        output.push(digit((a << 4) | (b >> 4)));
        output.push(digit((b << 2) | (c >> 6)));
        output.push(digit(c));
    }
    if let Some(&a) = tail.first() {
        let b = tail.get(1).copied().unwrap_or_default();
        output.push(digit(a >> 2));
        output.push(digit((a << 4) | (b >> 4)));
        output.push(if tail.len() == 2 { digit(b << 2) } else { '=' });
        output.push('=');
    }
    output
}

/// Decode an embedded image, ignoring ASCII whitespace in the same pass.
/// Require canonical tail bits and the exact number of padding characters.
pub fn decode_image(data: &str) -> Option<Vec<u8>> {
    let mut output = Vec::with_capacity(data.len() / 4 * 3);
    let mut quartet = [0u8; 4];
    let mut n = 0;
    let mut padded = false;
    for byte in data.bytes().filter(|b| !b.is_ascii_whitespace()) {
        if padded {
            return None;
        }
        let code = SEXTET[usize::from(byte)];
        if code >= 64 && (byte != b'=' || n < 2) {
            return None;
        }
        quartet[n] = code;
        n += 1;
        if n != 4 {
            continue;
        }
        n = 0;
        let [a, b, c, d] = quartet;
        output.push((a << 2) | (b >> 4));
        if c == u8::MAX {
            if d != u8::MAX || b & 15 != 0 {
                return None;
            }
            padded = true;
        } else {
            output.push((b << 4) | (c >> 2));
            if d == u8::MAX {
                if c & 3 != 0 {
                    return None;
                }
                padded = true;
            } else {
                output.push((c << 6) | d);
            }
        }
    }
    (n == 0).then_some(output)
}
