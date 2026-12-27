//! Leafline's three metadata patterns and escaped, case-insensitive search.
//! No regex syntax, normalization, locale tailoring or multi-scalar folding.

pub fn weak_id(text: &str) -> bool {
    let bytes = text.as_bytes();
    if let [p, g, _, ..] = bytes
        && p.eq_ignore_ascii_case(&b'p')
        && g.eq_ignore_ascii_case(&b'g')
        && bytes[2..].iter().all(u8::is_ascii_digit)
    {
        return true;
    }
    match bytes.len() {
        4..=16 => {
            let n = bytes.iter().take_while(|b| b.is_ascii_lowercase()).count();
            (2..=10).contains(&n)
                && (2..=6).contains(&(bytes.len() - n))
                && bytes[n..].iter().all(u8::is_ascii_digit)
        }
        32..=64 => bytes.iter().all(u8::is_ascii_hexdigit),
        _ => false,
    }
}

fn decimal(c: char) -> bool {
    if c.is_ascii() {
        return c.is_ascii_digit();
    }
    let cp = c as u32;
    let i = DECIMALS.partition_point(|&(_, hi)| hi < cp);
    DECIMALS.get(i).is_some_and(|&(lo, _)| lo <= cp)
}

fn is_tag(tag: &str) -> bool {
    if let Some(version) = tag.strip_prefix(['v', 'V']) {
        version
            .split('.')
            .all(|n| !n.is_empty() && n.chars().all(decimal))
    } else {
        // None of these spellings contains k or s, the two ASCII letters
        // whose Unicode simple fold classes include non-ASCII characters.
        ["pg", "project gutenberg", "epub", "txt", "retail"]
            .iter()
            .any(|s| tag.eq_ignore_ascii_case(s))
    }
}

pub fn strip_tags(mut text: &str) -> &str {
    // The two delimiter classes in the original are independent: [pg) works.
    while let Some(body) = text.strip_suffix([']', ')'])
        && let Some((prefix, tag)) = body.rsplit_once(['[', '('])
        && is_tag(tag)
    {
        text = prefix.trim_end();
    }
    text
}

fn eat<'a>(text: &'a str, ascii: &str) -> Option<&'a str> {
    text.get(..ascii.len())?
        .eq_ignore_ascii_case(ascii)
        .then(|| &text[ascii.len()..])
}

/// Reader supplies one `clean` line. Fixed spaces in the prefix are literal;
/// whitespace around "by" and before the optional suffix may repeat.
pub fn gutenberg(text: &str) -> Option<(&str, &str)> {
    let text = eat(text, "the ").unwrap_or(text);
    let text = eat(text, "project gutenberg e")?;
    let text = text.strip_prefix('-').unwrap_or(text);
    let text = if let Some(text) = eat(text, "boo") {
        text.strip_prefix(['k', 'K', 'K'])?
    } else {
        eat(text, "text")?
    };
    let rest = eat(text, " of ")?;
    // Lazy nonempty title: take the first comma with a usable byline.
    for (i, _) in rest.match_indices(',') {
        let tail = &rest[i + 1..];
        if i == 0 || !tail.starts_with(char::is_whitespace) {
            continue;
        }
        let Some(after) = eat(tail.trim_start(), "by") else {
            continue;
        };
        let author = after.trim_start();
        if author.len() == after.len() {
            continue;
        }
        // Greedy whitespace can give back one scalar to the required (.+?).
        let author = if author.is_empty() {
            let (last, _) = after.char_indices().next_back()?;
            if last == 0 {
                continue;
            }
            &after[last..]
        } else {
            author
        };
        let first_end = author.chars().next()?.len_utf8();
        for (j, _) in author.match_indices("(#") {
            if j > first_end && author[..j].ends_with(char::is_whitespace) {
                return Some((&rest[..i], author[..j].trim_end()));
            }
        }
        return Some((&rest[..i], author));
    }
    None
}

// KMP over equivalence-class representatives, not lowercased UTF-8 bytes.
// One allocation per query, no scratch space proportional to the block size.
struct Step {
    key: u32,
    border: usize, // Longest proper prefix also ending at this position.
}

fn advance(steps: &[Step], mut n: usize, key: u32) -> usize {
    while steps[n].key != key {
        if n == 0 {
            return 0;
        }
        n = steps[n - 1].border;
    }
    n + 1
}

// Filter likely starts 16 bytes at a time, then verify with the scalar matcher.
use std::simd::{
    cmp::{SimdOrd, SimdPartialEq, SimdPartialOrd},
    u8x16,
};
pub struct Literal {
    steps: Vec<Step>,
    mask: u8x16,
    first: u8x16,
    second: u8x16,
    last: u64,
    clamp: u8x16,
    alias: u8x16,
}

impl Literal {
    pub fn new(query: &str) -> Option<Self> {
        let mut chars = query.chars();
        let key = fold(chars.next()?);
        let mut steps = Vec::new();
        steps.try_reserve_exact(1 + chars.clone().count()).ok()?;
        steps.push(Step { key, border: 0 });
        let mut border = 0;
        for c in chars {
            let key = fold(c);
            border = advance(&steps, border, key);
            steps.push(Step { key, border });
        }
        let first = u8::try_from(key).unwrap_or(0x80);
        let mask = if first.is_ascii_uppercase() {
            !0x20u8
        } else {
            0xff
        };
        let second = steps.get(1).map(|s| s.key as u8).unwrap_or(0) | 0x20;
        // Retain all high bytes for non-ASCII, only possible alias leads otherwise.
        let clamp = if key >= 128 { 0x80 } else { 0xff };
        let alias = match key {
            83 => 0xc5,
            75 => 0xe2,
            _ => clamp,
        };
        Some(Self {
            alias: u8x16::splat(alias),
            clamp: u8x16::splat(clamp),
            first: u8x16::splat(first),
            mask: u8x16::splat(mask),
            second: u8x16::splat(second),
            last: if steps.len() == 1 { 0xffff } else { 0x8000 },
            steps,
        })
    }

    pub fn find_iter<'a>(&'a self, hay: &'a str) -> impl Iterator<Item = Hit> + 'a {
        let mut offset = 0;
        std::iter::from_fn(move || {
            let hit = self.find(hay.get(offset..)?)?;
            let start = offset + hit.start;
            offset += hit.end;
            Some(Hit { start, end: offset })
        })
        .fuse()
    }

    fn find(&self, text: &str) -> Option<Hit> {
        let bytes = text.as_bytes();
        let mut i = 0;
        let mut n = 0;
        let mut ascii_from = 0;
        while i < bytes.len() {
            if n == 0 {
                while let Some(word) = bytes[i..].first_chunk::<16>() {
                    let x = u8x16::from_array(*word);
                    let alias = x.simd_min(self.clamp).simd_eq(self.alias);
                    let first = (x & self.mask).simd_eq(self.first);
                    let second = (x | u8x16::splat(0x20)).simd_eq(self.second);
                    let next = ((second.to_bitmask() | x.simd_ge(u8x16::splat(128)).to_bitmask())
                        >> 1)
                        | self.last;
                    let hits = (first.to_bitmask() & next) | alias.to_bitmask();
                    if hits != 0 {
                        i += hits.trailing_zeros() as usize;
                        break;
                    }
                    i += 16;
                }
                // Realign after skipping an irrelevant UTF-8 lead byte.
                while !text.is_char_boundary(i) {
                    i += 1;
                }
            }
            let b = *bytes.get(i)?;
            let key = if b.is_ascii() {
                i += 1;
                u32::from(b.to_ascii_uppercase())
            } else {
                let c = text[i..].chars().next()?;
                i += c.len_utf8();
                ascii_from = i;
                fold(c)
            };
            n = advance(&self.steps, n, key);
            if n == self.steps.len() {
                // Simple folding preserves scalar count, not UTF-8 width.
                // Walk back only over complete non-overlapping matches, so
                // the total work (including recovering offsets) is linear.
                let start = if i - ascii_from >= n {
                    i - n
                } else {
                    text[..i].char_indices().nth_back(n - 1)?.0
                };
                return Some(Hit { start, end: i });
            }
        }
        None
    }
}

pub struct Hit {
    start: usize,
    end: usize,
}
impl Hit {
    pub fn start(&self) -> usize {
        self.start
    }
    pub fn end(&self) -> usize {
        self.end
    }
}

// All members of a simple fold class map to its smallest scalar. Store the
// difference in sparse 64-scalar pages; page zero means all identities.
fn fold(c: char) -> u32 {
    if c.is_ascii() {
        return c.to_ascii_uppercase() as u32;
    }
    let cp = c as usize;
    let Some(&page) = FOLD.pages.get(cp >> 6) else {
        return cp as u32;
    };
    cp as u32 - u32::from(FOLD.delta[page as usize][cp & 63])
}

struct Fold {
    pages: [u8; 1958],
    delta: [[u16; 64]; 59],
}

static FOLD: Fold = {
    let mut map = Fold {
        pages: [0; 1958],
        delta: [[0; 64]; 59],
    };
    let mut pages = 0;
    let mut i = 0;
    while i < RUNS.len() {
        let (mut cp, last, step, diff) = RUNS[i];
        while cp <= last {
            let slot = &mut map.pages[cp >> 6];
            if *slot == 0 {
                pages += 1;
                *slot = pages;
            }
            map.delta[*slot as usize][cp & 63] = diff;
            cp += step;
        }
        i += 1;
    }
    map
};

// Unicode 16.0.0 data derived from regex-syntax 0.8.12, src/unicode_tables/
// case_folding_simple.rs (ucd-generate --all-pairs) and perl_decimal.rs.
// From each non-ASCII scalar subtract the minimum in its class; ignore
// identities. Group successive equal differences by stride (1 or 2).
// Each row gives first, inclusive last, stride, difference.
#[rustfmt::skip]
const RUNS: &[(usize, usize, usize, u16)] = &[
    (0x00e0, 0x00f6, 1, 32),
    (0x00f8, 0x00fe, 1, 32),
    (0x0101, 0x012f, 2, 1),
    (0x0133, 0x0137, 2, 1),
    (0x013a, 0x0148, 2, 1),
    (0x014b, 0x0177, 2, 1),
    (0x0178, 0x0178, 1, 121),
    (0x017a, 0x017e, 2, 1),
    (0x017f, 0x017f, 1, 300),
    (0x0183, 0x0185, 2, 1),
    (0x0188, 0x0188, 1, 1),
    (0x018c, 0x018c, 1, 1),
    (0x0192, 0x0192, 1, 1),
    (0x0199, 0x0199, 1, 1),
    (0x01a1, 0x01a5, 2, 1),
    (0x01a8, 0x01a8, 1, 1),
    (0x01ad, 0x01ad, 1, 1),
    (0x01b0, 0x01b0, 1, 1),
    (0x01b4, 0x01b6, 2, 1),
    (0x01b9, 0x01b9, 1, 1),
    (0x01bd, 0x01bd, 1, 1),
    (0x01c5, 0x01c5, 1, 1),
    (0x01c6, 0x01c6, 1, 2),
    (0x01c8, 0x01c8, 1, 1),
    (0x01c9, 0x01c9, 1, 2),
    (0x01cb, 0x01cb, 1, 1),
    (0x01cc, 0x01cc, 1, 2),
    (0x01ce, 0x01dc, 2, 1),
    (0x01dd, 0x01dd, 1, 79),
    (0x01df, 0x01ef, 2, 1),
    (0x01f2, 0x01f2, 1, 1),
    (0x01f3, 0x01f3, 1, 2),
    (0x01f5, 0x01f5, 1, 1),
    (0x01f6, 0x01f6, 1, 97),
    (0x01f7, 0x01f7, 1, 56),
    (0x01f9, 0x021f, 2, 1),
    (0x0220, 0x0220, 1, 130),
    (0x0223, 0x0233, 2, 1),
    (0x023c, 0x023c, 1, 1),
    (0x023d, 0x023d, 1, 163),
    (0x0242, 0x0242, 1, 1),
    (0x0243, 0x0243, 1, 195),
    (0x0247, 0x024f, 2, 1),
    (0x0253, 0x0253, 1, 210),
    (0x0254, 0x0254, 1, 206),
    (0x0256, 0x0257, 1, 205),
    (0x0259, 0x0259, 1, 202),
    (0x025b, 0x025b, 1, 203),
    (0x0260, 0x0260, 1, 205),
    (0x0263, 0x0263, 1, 207),
    (0x0268, 0x0268, 1, 209),
    (0x0269, 0x0269, 1, 211),
    (0x026f, 0x026f, 1, 211),
    (0x0272, 0x0272, 1, 213),
    (0x0275, 0x0275, 1, 214),
    (0x0280, 0x0280, 1, 218),
    (0x0283, 0x0283, 1, 218),
    (0x0288, 0x0288, 1, 218),
    (0x0289, 0x0289, 1, 69),
    (0x028a, 0x028b, 1, 217),
    (0x028c, 0x028c, 1, 71),
    (0x0292, 0x0292, 1, 219),
    (0x0371, 0x0373, 2, 1),
    (0x0377, 0x0377, 1, 1),
    (0x0399, 0x0399, 1, 84),
    (0x039c, 0x039c, 1, 743),
    (0x03ac, 0x03ac, 1, 38),
    (0x03ad, 0x03af, 1, 37),
    (0x03b1, 0x03b8, 1, 32),
    (0x03b9, 0x03b9, 1, 116),
    (0x03ba, 0x03bb, 1, 32),
    (0x03bc, 0x03bc, 1, 775),
    (0x03bd, 0x03c1, 1, 32),
    (0x03c2, 0x03c2, 1, 31),
    (0x03c3, 0x03cb, 1, 32),
    (0x03cc, 0x03cc, 1, 64),
    (0x03cd, 0x03ce, 1, 63),
    (0x03d0, 0x03d0, 1, 62),
    (0x03d1, 0x03d1, 1, 57),
    (0x03d5, 0x03d5, 1, 47),
    (0x03d6, 0x03d6, 1, 54),
    (0x03d7, 0x03d7, 1, 8),
    (0x03d9, 0x03ef, 2, 1),
    (0x03f0, 0x03f0, 1, 86),
    (0x03f1, 0x03f1, 1, 80),
    (0x03f3, 0x03f3, 1, 116),
    (0x03f4, 0x03f4, 1, 92),
    (0x03f5, 0x03f5, 1, 96),
    (0x03f8, 0x03f8, 1, 1),
    (0x03f9, 0x03f9, 1, 7),
    (0x03fb, 0x03fb, 1, 1),
    (0x03fd, 0x03ff, 1, 130),
    (0x0430, 0x044f, 1, 32),
    (0x0450, 0x045f, 1, 80),
    (0x0461, 0x0481, 2, 1),
    (0x048b, 0x04bf, 2, 1),
    (0x04c2, 0x04ce, 2, 1),
    (0x04cf, 0x04cf, 1, 15),
    (0x04d1, 0x052f, 2, 1),
    (0x0561, 0x0586, 1, 48),
    (0x13f8, 0x13fd, 1, 8),
    (0x1c80, 0x1c80, 1, 6254),
    (0x1c81, 0x1c81, 1, 6253),
    (0x1c82, 0x1c82, 1, 6244),
    (0x1c83, 0x1c84, 1, 6242),
    (0x1c85, 0x1c85, 1, 6243),
    (0x1c86, 0x1c86, 1, 6236),
    (0x1c87, 0x1c87, 1, 6181),
    (0x1c8a, 0x1c8a, 1, 1),
    (0x1c90, 0x1cba, 1, 3008),
    (0x1cbd, 0x1cbf, 1, 3008),
    (0x1e01, 0x1e95, 2, 1),
    (0x1e9b, 0x1e9b, 1, 59),
    (0x1e9e, 0x1e9e, 1, 7615),
    (0x1ea1, 0x1eff, 2, 1),
    (0x1f08, 0x1f0f, 1, 8),
    (0x1f18, 0x1f1d, 1, 8),
    (0x1f28, 0x1f2f, 1, 8),
    (0x1f38, 0x1f3f, 1, 8),
    (0x1f48, 0x1f4d, 1, 8),
    (0x1f59, 0x1f5f, 2, 8),
    (0x1f68, 0x1f6f, 1, 8),
    (0x1f88, 0x1f8f, 1, 8),
    (0x1f98, 0x1f9f, 1, 8),
    (0x1fa8, 0x1faf, 1, 8),
    (0x1fb8, 0x1fb9, 1, 8),
    (0x1fba, 0x1fbb, 1, 74),
    (0x1fbc, 0x1fbc, 1, 9),
    (0x1fbe, 0x1fbe, 1, 7289),
    (0x1fc8, 0x1fcb, 1, 86),
    (0x1fcc, 0x1fcc, 1, 9),
    (0x1fd3, 0x1fd3, 1, 7235),
    (0x1fd8, 0x1fd9, 1, 8),
    (0x1fda, 0x1fdb, 1, 100),
    (0x1fe3, 0x1fe3, 1, 7219),
    (0x1fe8, 0x1fe9, 1, 8),
    (0x1fea, 0x1feb, 1, 112),
    (0x1fec, 0x1fec, 1, 7),
    (0x1ff8, 0x1ff9, 1, 128),
    (0x1ffa, 0x1ffb, 1, 126),
    (0x1ffc, 0x1ffc, 1, 9),
    (0x2126, 0x2126, 1, 7549),
    (0x212a, 0x212a, 1, 8415),
    (0x212b, 0x212b, 1, 8294),
    (0x214e, 0x214e, 1, 28),
    (0x2170, 0x217f, 1, 16),
    (0x2184, 0x2184, 1, 1),
    (0x24d0, 0x24e9, 1, 26),
    (0x2c30, 0x2c5f, 1, 48),
    (0x2c61, 0x2c61, 1, 1),
    (0x2c62, 0x2c62, 1, 10743),
    (0x2c63, 0x2c63, 1, 3814),
    (0x2c64, 0x2c64, 1, 10727),
    (0x2c65, 0x2c65, 1, 10795),
    (0x2c66, 0x2c66, 1, 10792),
    (0x2c68, 0x2c6c, 2, 1),
    (0x2c6d, 0x2c6d, 1, 10780),
    (0x2c6e, 0x2c6e, 1, 10749),
    (0x2c6f, 0x2c6f, 1, 10783),
    (0x2c70, 0x2c70, 1, 10782),
    (0x2c73, 0x2c73, 1, 1),
    (0x2c76, 0x2c76, 1, 1),
    (0x2c7e, 0x2c7f, 1, 10815),
    (0x2c81, 0x2ce3, 2, 1),
    (0x2cec, 0x2cee, 2, 1),
    (0x2cf3, 0x2cf3, 1, 1),
    (0x2d00, 0x2d25, 1, 7264),
    (0x2d27, 0x2d27, 1, 7264),
    (0x2d2d, 0x2d2d, 1, 7264),
    (0xa641, 0xa649, 2, 1),
    (0xa64a, 0xa64a, 1, 35266),
    (0xa64b, 0xa64b, 1, 35267),
    (0xa64d, 0xa66d, 2, 1),
    (0xa681, 0xa69b, 2, 1),
    (0xa723, 0xa72f, 2, 1),
    (0xa733, 0xa76f, 2, 1),
    (0xa77a, 0xa77c, 2, 1),
    (0xa77d, 0xa77d, 1, 35332),
    (0xa77f, 0xa787, 2, 1),
    (0xa78c, 0xa78c, 1, 1),
    (0xa78d, 0xa78d, 1, 42280),
    (0xa791, 0xa793, 2, 1),
    (0xa797, 0xa7a9, 2, 1),
    (0xa7aa, 0xa7aa, 1, 42308),
    (0xa7ab, 0xa7ab, 1, 42319),
    (0xa7ac, 0xa7ac, 1, 42315),
    (0xa7ad, 0xa7ad, 1, 42305),
    (0xa7ae, 0xa7ae, 1, 42308),
    (0xa7b0, 0xa7b0, 1, 42258),
    (0xa7b1, 0xa7b1, 1, 42282),
    (0xa7b2, 0xa7b2, 1, 42261),
    (0xa7b5, 0xa7c3, 2, 1),
    (0xa7c4, 0xa7c4, 1, 48),
    (0xa7c5, 0xa7c5, 1, 42307),
    (0xa7c6, 0xa7c6, 1, 35384),
    (0xa7c8, 0xa7ca, 2, 1),
    (0xa7cb, 0xa7cb, 1, 42343),
    (0xa7cd, 0xa7cd, 1, 1),
    (0xa7d1, 0xa7d1, 1, 1),
    (0xa7d7, 0xa7db, 2, 1),
    (0xa7dc, 0xa7dc, 1, 42561),
    (0xa7f6, 0xa7f6, 1, 1),
    (0xab53, 0xab53, 1, 928),
    (0xab70, 0xabbf, 1, 38864),
    (0xfb06, 0xfb06, 1, 1),
    (0xff41, 0xff5a, 1, 32),
    (0x10428, 0x1044f, 1, 40),
    (0x104d8, 0x104fb, 1, 40),
    (0x10597, 0x105a1, 1, 39),
    (0x105a3, 0x105b1, 1, 39),
    (0x105b3, 0x105b9, 1, 39),
    (0x105bb, 0x105bc, 1, 39),
    (0x10cc0, 0x10cf2, 1, 64),
    (0x10d70, 0x10d85, 1, 32),
    (0x118c0, 0x118df, 1, 32),
    (0x16e60, 0x16e7f, 1, 32),
    (0x1e922, 0x1e943, 1, 34),
];

// Inclusive Unicode Decimal_Number (Nd) ranges.
#[rustfmt::skip]
const DECIMALS: &[(u32, u32)] = &[
    (0x0030, 0x0039),
    (0x0660, 0x0669),
    (0x06f0, 0x06f9),
    (0x07c0, 0x07c9),
    (0x0966, 0x096f),
    (0x09e6, 0x09ef),
    (0x0a66, 0x0a6f),
    (0x0ae6, 0x0aef),
    (0x0b66, 0x0b6f),
    (0x0be6, 0x0bef),
    (0x0c66, 0x0c6f),
    (0x0ce6, 0x0cef),
    (0x0d66, 0x0d6f),
    (0x0de6, 0x0def),
    (0x0e50, 0x0e59),
    (0x0ed0, 0x0ed9),
    (0x0f20, 0x0f29),
    (0x1040, 0x1049),
    (0x1090, 0x1099),
    (0x17e0, 0x17e9),
    (0x1810, 0x1819),
    (0x1946, 0x194f),
    (0x19d0, 0x19d9),
    (0x1a80, 0x1a89),
    (0x1a90, 0x1a99),
    (0x1b50, 0x1b59),
    (0x1bb0, 0x1bb9),
    (0x1c40, 0x1c49),
    (0x1c50, 0x1c59),
    (0xa620, 0xa629),
    (0xa8d0, 0xa8d9),
    (0xa900, 0xa909),
    (0xa9d0, 0xa9d9),
    (0xa9f0, 0xa9f9),
    (0xaa50, 0xaa59),
    (0xabf0, 0xabf9),
    (0xff10, 0xff19),
    (0x104a0, 0x104a9),
    (0x10d30, 0x10d39),
    (0x10d40, 0x10d49),
    (0x11066, 0x1106f),
    (0x110f0, 0x110f9),
    (0x11136, 0x1113f),
    (0x111d0, 0x111d9),
    (0x112f0, 0x112f9),
    (0x11450, 0x11459),
    (0x114d0, 0x114d9),
    (0x11650, 0x11659),
    (0x116c0, 0x116c9),
    (0x116d0, 0x116e3),
    (0x11730, 0x11739),
    (0x118e0, 0x118e9),
    (0x11950, 0x11959),
    (0x11bf0, 0x11bf9),
    (0x11c50, 0x11c59),
    (0x11d50, 0x11d59),
    (0x11da0, 0x11da9),
    (0x11f50, 0x11f59),
    (0x16130, 0x16139),
    (0x16a60, 0x16a69),
    (0x16ac0, 0x16ac9),
    (0x16b50, 0x16b59),
    (0x16d70, 0x16d79),
    (0x1ccf0, 0x1ccf9),
    (0x1d7ce, 0x1d7ff),
    (0x1e140, 0x1e149),
    (0x1e2f0, 0x1e2f9),
    (0x1e4f0, 0x1e4f9),
    (0x1e5f1, 0x1e5fa),
    (0x1e950, 0x1e959),
    (0x1fbf0, 0x1fbf9),
];

/*
Copyright (c) 2014 The Rust Project Developers

Permission is hereby granted, free of charge, to any
person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the
Software without restriction, including without
limitation the rights to use, copy, modify, merge,
publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software
is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice
shall be included in all copies or substantial portions
of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF
ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED
TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT
SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR
IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.

UNICODE, INC. LICENSE AGREEMENT - DATA FILES AND SOFTWARE

Unicode Data Files include all data files under the directories
http://www.unicode.org/Public/, http://www.unicode.org/reports/,
http://www.unicode.org/cldr/data/, http://source.icu-project.org/repos/icu/, and
http://www.unicode.org/utility/trac/browser/.

Unicode Data Files do not include PDF online code charts under the
directory http://www.unicode.org/Public/.

Software includes any source code published in the Unicode Standard
or under the directories
http://www.unicode.org/Public/, http://www.unicode.org/reports/,
http://www.unicode.org/cldr/data/, http://source.icu-project.org/repos/icu/, and
http://www.unicode.org/utility/trac/browser/.

NOTICE TO USER: Carefully read the following legal agreement.
BY DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING UNICODE INC.'S
DATA FILES ("DATA FILES"), AND/OR SOFTWARE ("SOFTWARE"),
YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
TERMS AND CONDITIONS OF THIS AGREEMENT.
IF YOU DO NOT AGREE, DO NOT DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE
THE DATA FILES OR SOFTWARE.

COPYRIGHT AND PERMISSION NOTICE

Copyright © 1991-2018 Unicode, Inc. All rights reserved.
Distributed under the Terms of Use in http://www.unicode.org/copyright.html.

Permission is hereby granted, free of charge, to any person obtaining
a copy of the Unicode data files and any associated documentation
(the "Data Files") or Unicode software and any associated documentation
(the "Software") to deal in the Data Files or Software
without restriction, including without limitation the rights to use,
copy, modify, merge, publish, distribute, and/or sell copies of
the Data Files or Software, and to permit persons to whom the Data Files
or Software are furnished to do so, provided that either
(a) this copyright and permission notice appear with all copies
of the Data Files or Software, or
(b) this copyright and permission notice appear in associated
Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF
ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT OF THIRD PARTY RIGHTS.
IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS
NOTICE BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL
DAMAGES, OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE,
DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER
TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
PERFORMANCE OF THE DATA FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder
shall not be used in advertising or otherwise to promote the sale,
use or other dealings in these Data Files or Software without prior
written authorization of the copyright holder.
*/

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ids_are_ascii() {
        for id in [
            "ab01",
            "abcdefghij123456",
            "pG0",
            "PG123456789",
            &"F".repeat(64),
        ] {
            assert!(weak_id(id), "{id}");
        }
        for id in [
            "",
            "ab1",
            "AB01",
            "Abc１２",
            "pg",
            "PG٠",
            "1984",
            &"0".repeat(65),
        ] {
            assert!(!weak_id(id), "{id}");
        }
    }

    #[test]
    fn tag_suffixes() {
        assert_eq!(strip_tags("作  [Pg)(epub]  [V١.０𝟚.𑯰]"), "作");
        assert_eq!(strip_tags("[(Retail)[txt]"), "[");
        for s in [
            "[V]",
            "(v.1)",
            "[v٢.]",
            "[v2..3]",
            "(v²)",
            "[PG] ",
            "[project  gutenberg]",
        ] {
            assert_eq!(strip_tags(s), s);
        }
    }

    #[test]
    fn byline() {
        assert_eq!(
            gutenberg("The Project Gutenberg E-BooK of A, b,  By   名  (#12"),
            Some(("A, b", "名"))
        );
        assert_eq!(
            gutenberg("project gutenberg etext of 荷, by  J, by K"),
            Some(("荷", "J, by K"))
        );
        assert_eq!(
            gutenberg("project gutenberg ebook of t, by  "),
            Some(("t", " "))
        );
        assert_eq!(gutenberg("project gutenberg ebook of t, by "), None);
        assert_eq!(gutenberg("project gutenberg ebook of , by J"), None);
    }

    fn hits(q: &str, hay: &str) -> Vec<(usize, usize)> {
        Literal::new(q)
            .unwrap()
            .find_iter(hay)
            .map(|m| (m.start(), m.end()))
            .collect()
    }

    #[test]
    fn simple_folds_and_offsets() {
        assert!(Literal::new("").is_none());
        assert_eq!(hits("KS", "001234567KſkS"), [(9, 14), (14, 16)]);
        assert_eq!(hits("Σ", "aσΣς"), [(1, 3), (3, 5), (5, 7)]);
        assert_eq!(hits("ẞ", "SSßß"), [(2, 4), (4, 6)]);
        assert_eq!(hits("İ", "ıiIİ"), [(4, 6)]);
        assert_eq!(hits(".*", "a.*.*"), [(1, 3), (3, 5)]);
        assert_eq!(hits("aa", "AAAAA"), [(0, 2), (2, 4)]);
        assert_eq!(hits("KKKz", "KKKKkZ"), [(4, 10)]);
    }
}
