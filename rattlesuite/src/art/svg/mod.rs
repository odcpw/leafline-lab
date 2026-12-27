//! Restricted static SVG. Never load files, external references, fonts or a
//! second SVG. Rasterize the complete painting onto white before reducing it.

mod lettering;
mod path;
mod style;

use super::{Image, raster};
use crate::xml::{Event, attr, local, scan};
use style::{Paint, Rule};

struct View {
    x: f64,
    y: f64,
    sx: f64,
    sy: f64,
    width: f64,
    height: f64,
}

fn number(value: &str) -> Option<f64> {
    let s = value.trim();
    if s.len() > 32 {
        return None;
    }
    let n = s.parse::<f64>().ok()?;
    if n.abs() <= 1_000_000.0 { Some(n) } else { None }
}

fn length(s: &str, default: f64) -> Option<f64> {
    let text = s.trim();
    if text.is_empty() {
        Some(default)
    } else {
        number(text.strip_suffix("px").unwrap_or(text))
    }
}

fn position(s: &str, axis: f64) -> Option<f64> {
    if let Some(percent) = s.trim().strip_suffix('%') {
        Some(number(percent)? * axis / 100.0)
    } else {
        length(s, 0.0)
    }
}

fn fit(attrs: &[(String, String)], w: f64, h: f64, sw: f64, sh: f64) -> Option<View> {
    if sw < 0.001 || sh < 0.001 || w < 0.001 || h < 0.001 {
        return None;
    }
    let mut sx = w / sw;
    let mut sy = h / sh;
    match attr(attrs, "preserveaspectratio").trim() {
        "" | "xMidYMid" | "xMidYMid meet" => {
            sx = sx.min(sy);
            sy = sx;
        }
        "none" => (),
        _ => return None,
    }
    Some(View {
        x: (w - sw * sx) / 2.0,
        y: (h - sh * sy) / 2.0,
        sx,
        sy,
        width: w / sx,
        height: h / sy,
    })
}

fn viewport(attrs: &[(String, String)]) -> Option<(View, Image)> {
    let box_value = attr(attrs, "viewbox");
    let mut bounds = [0.0; 4];
    if !box_value.is_empty() {
        let mut fields = path::Numbers::new(box_value);
        for item in &mut bounds {
            *item = fields.read()?;
        }
        if fields.peek().is_some() || bounds[2] <= 0.0 || bounds[3] <= 0.0 {
            return None;
        }
    }
    let width = length(attr(attrs, "width"), bounds[2])?;
    let height = length(attr(attrs, "height"), bounds[3])?;
    if width < 1.0 || height < 1.0 {
        return None;
    }
    if box_value.is_empty() {
        bounds[2] = width;
        bounds[3] = height;
    }
    let mut view = fit(attrs, width, height, bounds[2], bounds[3])?;
    let scale = (2400.0 / width.max(height)).min(1.0);
    view.x = (view.x - bounds[0] * view.sx) * scale;
    view.y = (view.y - bounds[1] * view.sy) * scale;
    view.sx *= scale;
    view.sy *= scale;
    let w = ((width * scale).ceil() as usize).clamp(1, 2400);
    let h = ((height * scale).ceil() as usize).clamp(1, 2400);
    Some((
        view,
        Image {
            w,
            h,
            pixels: vec![255u8; 4 * w * h],
        },
    ))
}

fn base64(s: &str) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(s.len() / 4 * 3);
    let mut bits = 0u32;
    let mut count = 0;
    let mut padding = 0;
    for &byte in s.as_bytes() {
        let digit = match byte {
            b'A'..=b'Z' => byte - b'A',
            b'a'..=b'z' => byte - b'a' + 26,
            b'0'..=b'9' => byte - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            b'=' => {
                padding += 1;
                continue;
            }
            b' ' | b'\r' | b'\n' | b'\t' => continue,
            _ => return None,
        };
        if padding > 0 {
            return None;
        }
        bits = (bits << 6) | digit as u32;
        count += 6;
        if count >= 8 {
            count -= 8;
            out.push((bits >> count) as u8);
            bits &= (1u32 << count) - 1;
        }
    }
    if bits != 0 || count > 4 || count != 2 * padding {
        return None;
    }
    Some(out)
}

fn blend(canvas: &mut Image, x: usize, y: usize, color: &[u8], alpha: u32) {
    let start = 4 * (y * canvas.w + x);
    let pixel = &mut canvas.pixels[start..start + 4];
    for i in 0..3 {
        pixel[i] = ((color[i] as u32 * alpha + pixel[i] as u32 * (255 - alpha) + 127) / 255) as u8;
    }
}

fn image_layer(canvas: &mut Image, view: &View, attrs: &[(String, String)], paint: Paint) -> Option<()> {
    let w = length(attr(attrs, "width"), 0.0)?;
    let h = length(attr(attrs, "height"), 0.0)?;
    let x = length(attr(attrs, "x"), 0.0)?;
    let y = length(attr(attrs, "y"), 0.0)?;
    let href = attr(attrs, "href");
    let xlink = attr(attrs, "xlink:href");
    if !href.is_empty() && !xlink.is_empty() && href != xlink {
        return None;
    }
    let url = if href.is_empty() { xlink } else { href };
    let (mime, payload) = url.trim().split_once(',')?;
    let signature: &[u8] = match mime {
        "data:image/png;base64" => b"\x89PNG",
        "data:image/gif;base64" => b"GIF",
        "data:image/jpeg;base64" => b"\xff\xd8",
        _ => return None,
    };
    let bytes = base64(payload)?;
    if !bytes.starts_with(signature) {
        return None;
    }
    let source = raster(&bytes)?;
    let placement = fit(attrs, w, h, source.w as f64, source.h as f64)?;
    let left = view.x + (x + placement.x) * view.sx;
    let top = view.y + (y + placement.y) * view.sy;
    let sx = placement.sx * view.sx;
    let sy = placement.sy * view.sy;
    // An exactly aligned, unscaled opaque JPEG covering the whole canvas
    // overwrites every previous color. The JPEG decoder always emits alpha
    // 255, and the SVG canvas stays opaque under all its drawing operations.
    if mime == "data:image/jpeg;base64" && paint.opacity == 1.0
        && left == 0.0 && top == 0.0 && sx == 1.0 && sy == 1.0
        && source.w == canvas.w && source.h == canvas.h
    {
        canvas.pixels = source.pixels;
        return Some(());
    }
    for row in 0..canvas.h {
        let v = (row as f64 + 0.5 - top) / sy;
        if v < 0.0 || v >= source.h as f64 {
            continue;
        }
        for col in 0..canvas.w {
            let u = (col as f64 + 0.5 - left) / sx;
            if u >= 0.0 && u < source.w as f64 {
                let start = 4 * (v as usize * source.w + u as usize);
                let p = &source.pixels[start..start + 4];
                let a = (p[3] as f64 * paint.opacity).round() as u32;
                blend(canvas, col, row, p, a);
            }
        }
    }
    Some(())
}

fn supported(attrs: &[(String, String)]) -> bool {
    for (key, value) in attrs {
        if local(key).starts_with("on") {
            return false;
        }
        match key.as_str() {
            "transform" | "clip-path" | "mask" | "filter" | "display" | "visibility" => {
                return false;
            }
            "stroke" if value.as_str() != "none" => return false,
            _ => (),
        }
    }
    true
}

pub(super) fn decode(bytes: &[u8]) -> Option<Image> {
    if bytes.len() > 8_388_608 {
        return None;
    }
    let text = std::str::from_utf8(bytes).ok()?;
    if !text.contains("<svg") || text.contains("<!DOCTYPE") || text.contains("<!ENTITY") {
        return None;
    }
    let events = scan(text).ok()?;
    if events.len() > 8192 {
        return None;
    }
    let mut root = None;
    let mut label = None;
    let mut stack: Vec<(String, Paint)> = Vec::new();
    let mut rules: Vec<Rule> = Vec::new();
    let mut painted = false;
    let mut embedded = false;
    let mut budget = 64_000_000usize;
    for event in events {
        match event {
            Event::Open(name, attrs) => {
                let tag = local(&name);
                if !supported(&attrs) || stack.len() >= 64 {
                    return None;
                }
                let parent = if let Some((parent_name, paint)) = stack.last() {
                    if parent_name.as_str() != "g" && parent_name.as_str() != "svg" {
                        return None;
                    }
                    *paint
                } else {
                    if root.is_some() || tag != "svg" {
                        return None;
                    }
                    root = Some(viewport(&attrs)?);
                    Paint::black()
                };
                let paint = style::resolve(parent, tag, &attrs, &rules)?;
                let (view, canvas) = root.as_mut()?;
                match tag {
                    "svg" if stack.is_empty() => (),
                    "g" | "title" | "desc" => (),
                    "style" if !painted => (),
                    "image" if !embedded => {
                        image_layer(canvas, view, &attrs, paint)?;
                        embedded = true;
                        painted = true;
                    }
                    "text" => label = Some(lettering::Label::new(view, &attrs)?),
                    "path" | "rect" | "ellipse" | "circle" | "polygon" | "polyline" => {
                        path::draw(canvas, view, tag, &attrs, paint, &mut budget)?;
                        painted = true;
                    }
                    _ => return None,
                }
                stack.push((String::from(tag), paint));
            }
            Event::Close(name) => {
                let (open, paint) = stack.pop()?;
                if open.as_str() != local(&name) {
                    return None;
                }
                if open.as_str() == "text" {
                    let (view, canvas) = root.as_mut()?;
                    label.take()?.draw(canvas, view, paint, &mut budget)?;
                    painted = true;
                }
            }
            Event::Text(text) => {
                if let Some(active) = label.as_mut() {
                    active.append(&text)?;
                } else if !text.trim().is_empty() {
                    let (name, _) = stack.last()?;
                    match name.as_str() {
                        "style" => style::sheet(&text, &mut rules)?,
                        "title" | "desc" => (),
                        _ => return None,
                    }
                }
            }
        }
    }
    if !stack.is_empty() || !painted {
        return None;
    }
    let (_, canvas) = root?;
    Some(canvas)
}
