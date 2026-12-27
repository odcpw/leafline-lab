//! Small presentation subset used for outlined lettering. Only type/class
//! selectors and solid fills; never evaluate URL paints or CSS imports.
use super::{attr, number};

#[derive(Clone, Copy)]
pub(super) struct Paint {
    pub color: [u8; 4],
    pub opacity: f64,
    pub fill_opacity: f64,
    pub even_odd: bool,
    pub size: f64,
    pub anchor: f64,
}

impl Paint {
    pub fn black() -> Paint {
        Paint {
            color: [0, 0, 0, 255],
            opacity: 1.0,
            fill_opacity: 1.0,
            even_odd: false,
            size: 16.0,
            anchor: 0.0,
        }
    }
}

fn digit(c: u8) -> Option<u8> {
    match c {
        b'0'..=b'9' => Some(c - b'0'),
        b'a'..=b'f' => Some(c - b'a' + 10),
        b'A'..=b'F' => Some(c - b'A' + 10),
        _ => None,
    }
}

fn color(s: &str) -> Option<[u8; 4]> {
    match s {
        "none" | "transparent" => Some([0, 0, 0, 0]),
        "black" => Some([0, 0, 0, 255]),
        "white" => Some([255; 4]),
        "red" => Some([255, 0, 0, 255]),
        "green" => Some([0, 128, 0, 255]),
        "blue" => Some([0, 0, 255, 255]),
        _ => {
            let raw = s.strip_prefix('#')?.as_bytes();
            let mut rgba = [255u8; 4];
            if raw.len() == 3 || raw.len() == 4 {
                for i in 0..raw.len() {
                    rgba[i] = digit(raw[i])? * 17;
                }
            } else if raw.len() == 6 || raw.len() == 8 {
                for i in 0..raw.len() / 2 {
                    rgba[i] = digit(raw[2 * i])? * 16 + digit(raw[2 * i + 1])?;
                }
            } else {
                return None;
            }
            Some(rgba)
        }
    }
}

#[derive(Default)]
struct Patch {
    fill: Option<[u8; 4]>,
    opacity: Option<f64>,
    fill_opacity: Option<f64>,
    even_odd: Option<bool>,
    size: Option<f64>,
    anchor: Option<f64>,
}

impl Patch {
    fn set(&mut self, name: &str, value: &str) -> Option<()> {
        let v = value.trim();
        match name {
            "font-size" => {
                let size = super::length(v, 16.0)?;
                if size < 0.0 {
                    return None;
                }
                self.size = Some(size);
            }
            "text-anchor" => {
                self.anchor = Some(match v {
                    "start" => 0.0,
                    "middle" => 0.5,
                    "end" => 1.0,
                    _ => return None,
                });
            }
            "font-family" => (), // Always use the built-in glyphs.
            "fill" => self.fill = Some(color(v)?),
            "opacity" => self.opacity = Some(number(v)?.clamp(0.0, 1.0)),
            "fill-opacity" => self.fill_opacity = Some(number(v)?.clamp(0.0, 1.0)),
            "fill-rule" if v == "evenodd" || v == "nonzero" => self.even_odd = Some(v == "evenodd"),
            "stroke" if v == "none" => (),
            _ => return None,
        }
        Some(())
    }

    fn parse(text: &str) -> Option<Patch> {
        let mut patch = Patch::default();
        for declaration in text.split(';') {
            if !declaration.trim().is_empty() {
                let (key, value) = declaration.split_once(':')?;
                patch.set(key.trim(), value)?;
            }
        }
        Some(patch)
    }

    fn apply(&self, paint: &mut Paint) {
        if let Some(v) = self.size {
            paint.size = v;
        }
        if let Some(v) = self.anchor {
            paint.anchor = v;
        }
        if let Some(v) = self.fill {
            paint.color = v;
        }
        if let Some(v) = self.opacity {
            paint.opacity = v;
        }
        if let Some(v) = self.fill_opacity {
            paint.fill_opacity = v;
        }
        if let Some(v) = self.even_odd {
            paint.even_odd = v;
        }
    }
}

pub(super) struct Rule {
    class: bool,
    name: String,
    patch: Patch,
}

pub(super) fn sheet(text: &str, rules: &mut Vec<Rule>) -> Option<()> {
    if text.len() > 16_384 {
        return None;
    }
    let mut rest = text.trim();
    while !rest.is_empty() {
        if rules.len() >= 64 {
            return None;
        }
        let (selector, block) = rest.split_once('{')?;
        let (content, next) = block.split_once('}')?;
        let selector = selector.trim();
        let name = selector.strip_prefix('.').unwrap_or(selector);
        if name.is_empty() || name.len() > 128 {
            return None;
        }
        for &c in name.as_bytes() {
            if !c.is_ascii_alphanumeric() && c != b'-' && c != b'_' {
                return None;
            }
        }
        rules.push(Rule {
            class: selector.starts_with('.'),
            name: String::from(name),
            patch: Patch::parse(content)?,
        });
        rest = next.trim();
    }
    Some(())
}

pub(super) fn resolve(parent: Paint, tag: &str, attrs: &[(String, String)], rules: &[Rule]) -> Option<Paint> {
    let mut paint = parent;
    paint.opacity = 1.0;
    let mut direct = Patch::default();
    for (key, value) in attrs {
        match key.as_str() {
            "fill" | "opacity" | "fill-opacity" | "fill-rule" | "font-size" | "text-anchor" => {
                direct.set(key, value)?;
            }
            _ => (),
        }
    }
    direct.apply(&mut paint);
    for rule in rules {
        if !rule.class && rule.name.as_str() == tag {
            rule.patch.apply(&mut paint);
        }
    }
    let classes = attr(attrs, "class");
    if classes.len() > 256 {
        return None;
    }
    for rule in rules {
        if rule.class {
            for class in classes.split_whitespace() {
                if rule.name.as_str() == class {
                    rule.patch.apply(&mut paint);
                }
            }
        }
    }
    let style = attr(attrs, "style");
    if !style.is_empty() {
        Patch::parse(style)?.apply(&mut paint);
    }
    paint.opacity *= parent.opacity;
    Some(paint)
}
