//! A non-validating, bounded XML reader for EPUB resources. Names on the stack
//! retain their source spelling; only the output events fold ASCII case. The
//! reader never resolves a URI, expands a DTD or reparses decoded text.

use crate::kernels::find;

mod entities;

// Match the source reader’s entry and XML node ceilings. Also cap stack
// depth and attribute counts; a single value can still span most of an SVG.
const MAX_BYTES: usize = 8_388_608;
const MAX_NODES: usize = 200_000;
const MAX_DEPTH: usize = 256;
const MAX_ATTRIBUTES: usize = 200_000;
const MAX_PER_TAG: usize = 128;

#[derive(Debug, PartialEq, Eq)]
pub enum Event {
    Open(String, Vec<(String, String)>),
    Close(String),
    Text(String),
}

/// Look up a qualified attribute name, never an unrelated prefix's local name.
pub fn attr<'a>(attrs: &'a [(String, String)], name: &str) -> &'a str {
    for (key, value) in attrs {
        if key.as_str() == name {
            return value.as_str();
        }
    }
    ""
}

pub fn local(name: &str) -> &str {
    let colon = find(name.as_bytes(), b':');
    if colon < name.len() {
        &name[colon + 1..]
    } else {
        name
    }
}

fn xml_char(c: char) -> bool {
    c == '\t' || c == '\n' || c == '\r' || (c >= ' ' && c != '\u{fffe}' && c != '\u{ffff}')
}

fn space(b: u8) -> bool {
    b == b' ' || b == b'\t' || b == b'\n' || b == b'\r'
}

// XML 1.0 (fifth edition) NameStartChar / NameChar, with ':' handled by name().
fn name_char(c: char, first: bool) -> bool {
    match c as u32 {
        65..=90 | 95 | 97..=122 | 0xc0..=0xd6 | 0xd8..=0xf6 | 0xf8..=0x2ff
        | 0x370..=0x37d | 0x37f..=0x1fff | 0x200c..=0x200d | 0x2070..=0x218f
        | 0x2c00..=0x2fef | 0x3001..=0xd7ff | 0xf900..=0xfdcf | 0xfdf0..=0xfffd
        | 0x10000..=0xeffff => true,
        45 | 46 | 48..=57 | 0xb7 | 0x300..=0x36f | 0x203f..=0x2040 => !first,
        _ => false,
    }
}

// All marks are short, non-empty ASCII literals. Advance by one after a partial
// match so an overlapping terminator (as in "]]]>") isn't skipped.
fn locate(text: &str, mark: &str) -> usize {
    let bytes = text.as_bytes();
    let needle = mark.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        i += find(&bytes[i..], needle[0]);
        if i == bytes.len() || bytes[i..].starts_with(needle) {
            break;
        }
        i += 1;
    }
    i
}

fn entity(name: &str) -> Option<char> {
    if !name.starts_with('#') {
        return entities::named(name);
    }
    let (digits, radix) = if name.starts_with("#x") || name.starts_with("#X") {
        (&name[2..], 16u32)
    } else {
        (&name[1..], 10u32)
    };
    // from_str_radix would otherwise accept a leading '+'.
    if digits.starts_with('+') {
        return None;
    }
    let code = u32::from_str_radix(digits, radix).ok()?;
    let c = char::from_u32(code)?;
    if xml_char(c) { Some(c) } else { None }
}

fn decode(text: &str) -> Result<String, &'static str> {
    let bytes = text.as_bytes();
    let mut out = String::with_capacity(bytes.len());
    let mut start = 0;
    loop {
        let amp = start + find(&bytes[start..], b'&');
        out.push_str(&text[start..amp]);
        if amp == bytes.len() {
            return Ok(out);
        }
        let from = amp + 1;
        let end = from + find(&bytes[from..], b';');
        if end == bytes.len() {
            return Err("unterminated entity reference");
        }
        let ch = entity(&text[from..end]).ok_or("invalid or unknown entity reference")?;
        out.push(ch);
        start = end + 1;
    }
}

fn attribute(text: &str) -> Result<String, &'static str> {
    let bytes = text.as_bytes();
    if find(bytes, b'<') < bytes.len() {
        return Err("unexpected '<' in attribute");
    }
    // Normalize literal whitespace before resolving e.g. &#10; and &#9;.
    if find(bytes, b'\n') < bytes.len() || find(bytes, b'\t') < bytes.len() {
        let normalized = text.replace('\n', " ").replace('\t', " ");
        return decode(normalized.as_str());
    }
    decode(text)
}

struct Cursor<'a> {
    rest: &'a str,
}

impl<'a> Cursor<'a> {
    fn byte(&self) -> u8 {
        if self.rest.is_empty() {
            0
        } else {
            self.rest.as_bytes()[0]
        }
    }

    // Each caller advances to an ASCII delimiter or by whole characters.
    fn take(&mut self, n: usize) -> &'a str {
        let (head, tail) = self.rest.split_at(n);
        self.rest = tail;
        head
    }

    fn eat(&mut self, prefix: &str) -> bool {
        if let Some(tail) = self.rest.strip_prefix(prefix) {
            self.rest = tail;
            return true;
        }
        false
    }

    fn spaces(&mut self) -> bool {
        let mut n = 0;
        let bytes = self.rest.as_bytes();
        while n < bytes.len() && space(bytes[n]) {
            n += 1;
        }
        self.take(n);
        n != 0
    }

    fn name(&mut self) -> Result<&'a str, &'static str> {
        let mut first = true;
        let mut qualified = false;
        let mut n = 0;
        for c in self.rest.chars() {
            if c == ':' {
                if first || qualified {
                    return Err("invalid namespace prefix");
                }
                qualified = true;
                first = true;
            } else if name_char(c, first) {
                first = false;
            } else {
                break;
            }
            n += c.len_utf8();
        }
        if first {
            return Err("expected a name");
        }
        Ok(self.take(n))
    }

    fn through(&mut self, mark: &str) -> Result<&'a str, &'static str> {
        let end = locate(self.rest, mark);
        if end == self.rest.len() {
            return Err("unterminated markup");
        }
        let body = self.take(end);
        self.take(mark.len());
        Ok(body)
    }

    fn quoted(&mut self) -> Result<&'a str, &'static str> {
        let quote = self.byte();
        if quote != b'\'' && quote != b'"' {
            return Err("expected a quoted value");
        }
        self.take(1);
        let end = find(self.rest.as_bytes(), quote);
        if end == self.rest.len() {
            return Err("unterminated quoted value");
        }
        let value = self.take(end);
        self.take(1);
        Ok(value)
    }

    fn value(&mut self) -> Result<&'a str, &'static str> {
        self.spaces();
        if !self.eat("=") {
            return Err("expected '=' after attribute name");
        }
        self.spaces();
        self.quoted()
    }

    fn comment(&mut self) -> Result<(), &'static str> {
        self.through("--")?;
        if !self.eat(">") {
            return Err("unexpected '--' in comment");
        }
        Ok(())
    }

    fn declaration(&mut self) -> Result<(), &'static str> {
        if !self.spaces() || !self.eat("version") {
            return Err("missing XML version");
        }
        let version = self.value()?;
        if version != "1.0" && version != "1.1" {
            return Err("unsupported XML version");
        }
        let mut separated = self.spaces();
        if separated && self.eat("encoding") {
            let encoding = self.value()?;
            if encoding.is_empty() || !encoding.as_bytes()[0].is_ascii_alphabetic() {
                return Err("invalid XML encoding name");
            }
            for &b in encoding.as_bytes() {
                if !b.is_ascii_alphanumeric() && b != b'.' && b != b'_' && b != b'-' {
                    return Err("invalid XML encoding name");
                }
            }
            separated = self.spaces();
        }
        if separated && self.eat("standalone") {
            let flag = self.value()?;
            if flag != "yes" && flag != "no" {
                return Err("invalid standalone declaration");
            }
            self.spaces();
        }
        if !self.eat("?>") {
            return Err("malformed XML declaration");
        }
        Ok(())
    }

    fn instruction(&mut self, at_start: bool) -> Result<(), &'static str> {
        let target = self.name()?;
        if target.eq_ignore_ascii_case("xml") {
            if !at_start || target != "xml" {
                return Err("invalid or misplaced XML declaration");
            }
            return self.declaration();
        }
        if !self.eat("?>") {
            if !self.spaces() {
                return Err("invalid processing instruction");
            }
            self.through("?>")?;
        }
        Ok(())
    }

    // Read the envelope, not the DTD grammar. Skip declarations with quoted
    // literals intact (including '>' or ']'). Parameter references are inert.
    fn subset(&mut self) -> Result<(), &'static str> {
        loop {
            self.spaces();
            if self.eat("]") {
                return Ok(());
            } else if self.eat("<!--") {
                self.comment()?;
            } else if self.eat("<?") {
                self.instruction(false)?;
            } else if self.eat("%") {
                self.name()?;
                if !self.eat(";") {
                    return Err("malformed DTD parameter reference");
                }
            } else if self.eat("<!") {
                let kind = self.name()?;
                if kind != "ELEMENT" && kind != "ATTLIST" && kind != "ENTITY" && kind != "NOTATION" {
                    return Err("unexpected DTD declaration");
                }
                if !self.spaces() {
                    return Err("invalid DTD declaration");
                }
                while !self.eat(">") {
                    if self.byte() == b'\'' || self.byte() == b'"' {
                        self.quoted()?;
                    } else {
                        let mut n = 0;
                        for &b in self.rest.as_bytes() {
                            if b == b'\'' || b == b'"' || b == b'>' || b == b'<' || b == b']' {
                                break;
                            }
                            n += 1;
                        }
                        if n == 0 {
                            return Err("unclosed DTD declaration");
                        }
                        self.take(n);
                    }
                }
            } else {
                return Err("invalid DOCTYPE internal subset");
            }
        }
    }

    fn doctype(&mut self) -> Result<(), &'static str> {
        if !self.spaces() {
            return Err("missing DOCTYPE name");
        }
        self.name()?;
        if self.spaces() {
            let public = self.eat("PUBLIC");
            if public || self.eat("SYSTEM") {
                if !self.spaces() {
                    return Err("missing DOCTYPE identifier");
                }
                self.quoted()?;
                if public {
                    if !self.spaces() {
                        return Err("missing DOCTYPE system identifier");
                    }
                    self.quoted()?;
                }
                self.spaces();
            }
        }
        if self.eat("[") {
            self.subset()?;
            self.spaces();
        }
        if !self.eat(">") {
            return Err("invalid DOCTYPE");
        }
        Ok(())
    }

    fn attributes(&mut self, remaining: &mut usize) -> Result<Vec<(String, String)>, &'static str> {
        let mut attrs: Vec<(String, String)> = Vec::new();
        loop {
            let separated = self.spaces();
            if self.byte() == b'>' || self.byte() == b'/' {
                return Ok(attrs);
            }
            if !separated {
                return Err("expected a space or end of tag");
            }
            if attrs.len() >= MAX_PER_TAG || *remaining == 0 {
                return Err("too many attributes");
            }
            *remaining -= 1;
            let key = self.name()?.to_ascii_lowercase();
            // Bound the duplicate scan locally, not by the document's size.
            for (old, _) in &attrs {
                if old.as_str() == key.as_str() {
                    return Err("duplicate attribute");
                }
            }
            let value = attribute(self.value()?)?;
            // A single attribute (often an id) need not reserve four pairs.
            if attrs.is_empty() && (self.byte() == b'>' || self.byte() == b'/') {
                attrs.reserve_exact(1);
            }
            attrs.push((key, value));
        }
    }

    fn document(&mut self) -> Result<Vec<Event>, &'static str> {
        self.eat("\u{feff}");
        let initial = self.rest.len();
        let mut events = Vec::new();
        let mut stack: Vec<&'a str> = Vec::new();
        let mut root = false;
        let mut doctype = false;
        let mut remaining = MAX_ATTRIBUTES;
        let mut nodes = 0usize;
        loop {
            if stack.is_empty() {
                self.spaces();
            }
            if self.rest.is_empty() {
                break;
            }
            if self.eat("</") {
                let name = self.name()?;
                self.spaces();
                if !self.eat(">") || stack.pop() != Some(name) {
                    return Err("invalid or mismatched closing tag");
                }
                events.push(Event::Close(name.to_ascii_lowercase()));
                continue;
            }
            nodes += 1;
            if nodes > MAX_NODES {
                return Err("too many XML nodes");
            }
            let at_start = self.rest.len() == initial;
            if !self.eat("<") {
                if stack.is_empty() {
                    return Err("text outside the root element");
                }
                let end = find(self.rest.as_bytes(), b'<');
                let text = self.take(end);
                if locate(text, "]]>") < text.len() {
                    return Err("unexpected ']]>' in character data");
                }
                events.push(Event::Text(decode(text)?));
            } else if self.eat("!--") {
                self.comment()?;
            } else if self.eat("?") {
                self.instruction(at_start)?;
            } else if self.eat("![CDATA[") {
                if stack.is_empty() {
                    return Err("CDATA outside the root element");
                }
                let text = self.through("]]>")?;
                if !text.is_empty() {
                    events.push(Event::Text(String::from(text)));
                }
            } else if self.eat("!DOCTYPE") {
                if root || doctype {
                    return Err("duplicate or misplaced DOCTYPE");
                }
                doctype = true;
                self.doctype()?;
            } else {
                if stack.len() >= MAX_DEPTH {
                    return Err("XML nesting limit exceeded");
                }
                if stack.is_empty() && root {
                    return Err("more than one root element");
                }
                root = true;
                let name = self.name()?;
                let attrs = self.attributes(&mut remaining)?;
                let empty = self.eat("/");
                if !self.eat(">") {
                    return Err("unterminated opening tag");
                }
                events.push(Event::Open(name.to_ascii_lowercase(), attrs));
                if empty {
                    events.push(Event::Close(name.to_ascii_lowercase()));
                } else {
                    stack.push(name);
                }
            }
        }
        if !root || !stack.is_empty() {
            return Err("missing or unclosed root element");
        }
        Ok(events)
    }
}

/// Scan one UTF-8 XML document. A self-closing tag yields both events. Text
/// around skipped markup and CDATA may arrive in consecutive Text events.
/// Prefixes are retained, not resolved; DTD-defined references are unsupported.
pub fn scan(input: &str) -> Result<Vec<Event>, String> {
    if input.len() > MAX_BYTES {
        return Err(String::from("XML exceeds 8 MiB"));
    }
    let mut cr = false;
    for c in input.chars() {
        if !xml_char(c) {
            return Err(String::from("invalid XML character"));
        }
        if c == '\r' {
            cr = true;
        }
    }
    // XML end-of-line normalization precedes tokenization, even for CDATA.
    if cr {
        let normalized = input.replace("\r\n", "\n").replace('\r', "\n");
        return read(normalized.as_str());
    }
    read(input)
}

fn read(input: &str) -> Result<Vec<Event>, String> {
    let mut cursor = Cursor { rest: input };
    match cursor.document() {
        Ok(events) => Ok(events),
        Err(reason) => {
            let offset = input.len() - cursor.rest.len();
            Err(format!("XML near byte {}: {}", offset, reason))
        }
    }
}
