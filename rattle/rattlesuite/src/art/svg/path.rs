//! Filled paths. Flatten curves in device space, close each subpath for the
//! fill, then integrate spans at four vertical samples and 1/16 pixel in x.
use super::{Image, Paint, View, attr, blend, number, position};

pub(super) struct Numbers<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> Numbers<'a> {
    pub fn new(s: &'a str) -> Numbers<'a> {
        Numbers {
            data: s.as_bytes(),
            pos: 0,
        }
    }

    pub fn peek(&mut self) -> Option<u8> {
        while self.pos < self.data.len() {
            let c = self.data[self.pos];
            if c != b',' && !c.is_ascii_whitespace() {
                return Some(c);
            }
            self.pos += 1;
        }
        None
    }

    fn eat(&mut self, a: u8, b: u8) -> bool {
        if self.pos < self.data.len() && (self.data[self.pos] == a || self.data[self.pos] == b) {
            self.pos += 1;
            true
        } else {
            false
        }
    }

    fn digits(&mut self) {
        while self.pos < self.data.len() && self.data[self.pos].is_ascii_digit() {
            self.pos += 1;
        }
    }

    pub fn read(&mut self) -> Option<f64> {
        self.peek()?;
        let start = self.pos;
        self.eat(b'+', b'-');
        self.digits();
        if self.eat(b'.', b'.') {
            self.digits();
        }
        if self.eat(b'e', b'E') {
            self.eat(b'+', b'-');
            self.digits();
        }
        number(std::str::from_utf8(&self.data[start..self.pos]).ok()?)
    }

    fn point(&mut self, origin: Point) -> Option<Point> {
        Some((origin.0 + self.read()?, origin.1 + self.read()?))
    }
}

type Point = (f64, f64);
type Edge = (Point, Point);

fn transform(view: &View, p: Point) -> Point {
    (view.x + p.0 * view.sx, view.y + p.1 * view.sy)
}

fn line(edges: &mut Vec<Edge>, a: Point, b: Point) {
    if a.1 != b.1 {
        edges.push((a, b));
    }
}

// Bound the error by the second differences of the control polygon. Cap
// subdivisions even if a very large curve crosses a tiny viewport.
fn bend(a: Point, b: Point, c: Point) -> f64 {
    (a.0 - 2.0 * b.0 + c.0).abs().max((a.1 - 2.0 * b.1 + c.1).abs())
}

fn cubic(edges: &mut Vec<Edge>, a: Point, b: Point, c: Point, d: Point) {
    let curvature = bend(a, b, c).max(bend(b, c, d));
    let mut n = 1usize;
    while n < 64 && ((n * n) as f64) < curvature * 4.0 {
        n *= 2;
    }
    let mut prev = a;
    for i in 1..n {
        let t = i as f64 / n as f64;
        let s = 1.0 - t;
        let k0 = s * s * s;
        let k1 = 3.0 * s * s * t;
        let k2 = 3.0 * s * t * t;
        let k3 = t * t * t;
        let p = (
            k0 * a.0 + k1 * b.0 + k2 * c.0 + k3 * d.0,
            k0 * a.1 + k1 * b.1 + k2 * c.1 + k3 * d.1,
        );
        line(edges, prev, p);
        prev = p;
    }
    line(edges, prev, d);
}

fn outline(text: &str, view: &View) -> Option<Vec<Edge>> {
    let mut fields = Numbers::new(text);
    let mut edges = Vec::new();
    let mut start = (0.0, 0.0);
    let mut p = start;
    let mut reflected = p;
    let mut command = 0u8;
    let mut moved = false;
    let mut count = 0usize;
    while let Some(c) = fields.peek() {
        count += 1;
        if count > 32_768 || edges.len() > 65_536 {
            return None;
        }
        if c.is_ascii_alphabetic() {
            command = c;
            fields.pos += 1;
        }
        let relative = command.is_ascii_lowercase();
        let origin = if relative { p } else { (0.0, 0.0) };
        let op = command.to_ascii_lowercase();
        if !moved && op != b'm' {
            return None;
        }
        let a = transform(view, p);
        if op == b'm' {
            line(&mut edges, a, transform(view, start));
            start = fields.point(origin)?;
            p = start;
            moved = true;
            command = if relative { b'l' } else { b'L' };
        } else if op == b'c' || op == b's' {
            let b = if op == b'c' {
                fields.point(origin)?
            } else {
                reflected
            };
            let c = fields.point(origin)?;
            p = fields.point(origin)?;
            cubic(
                &mut edges,
                a,
                transform(view, b),
                transform(view, c),
                transform(view, p),
            );
            reflected = (2.0 * p.0 - c.0, 2.0 * p.1 - c.1);
            continue;
        } else {
            p = match op {
                b'l' => fields.point(origin)?,
                b'h' => (origin.0 + fields.read()?, p.1),
                b'v' => (p.0, origin.1 + fields.read()?),
                b'z' => {
                    command = 0;
                    start
                }
                _ => return None,
            };
            line(&mut edges, a, transform(view, p));
        }
        reflected = p;
    }
    line(&mut edges, transform(view, p), transform(view, start));
    if moved { Some(edges) } else { None }
}

// Rounded rectangles and ellipses share four cubic quarter-arcs. Horizontal
// edges contribute no crossings to the scanline fill.
fn rounded(view: &View, x: f64, y: f64, w: f64, h: f64, rx: f64, ry: f64) -> Option<Vec<Edge>> {
    if w <= 0.0 || h <= 0.0 || rx < 0.0 || ry < 0.0 {
        return None;
    }
    let (l, t) = transform(view, (x, y));
    let (r, b) = transform(view, (x + w, y + h));
    if rx == 0.0 || ry == 0.0 {
        return Some(vec![((l, t), (l, b)), ((r, b), (r, t))]);
    }
    let dx = rx.min(w / 2.0) * view.sx;
    let dy = ry.min(h / 2.0) * view.sy;
    let a = 0.4477152501692064 * dx;
    let c = 0.4477152501692064 * dy;
    let mut edges = Vec::new();
    cubic(&mut edges, (l + dx, t), (l + a, t), (l, t + c), (l, t + dy));
    line(&mut edges, (l, t + dy), (l, b - dy));
    cubic(&mut edges, (l, b - dy), (l, b - c), (l + a, b), (l + dx, b));
    cubic(&mut edges, (r - dx, b), (r - a, b), (r, b - c), (r, b - dy));
    line(&mut edges, (r, b - dy), (r, t + dy));
    cubic(&mut edges, (r, t + dy), (r, t + c), (r - a, t), (r - dx, t));
    Some(edges)
}

fn shape(tag: &str, attrs: &[(String, String)], view: &View) -> Option<Vec<Edge>> {
    let mut rx = position(attr(attrs, "rx"), view.width)?;
    let mut ry = position(attr(attrs, "ry"), view.height)?;
    if tag == "rect" {
        let x = position(attr(attrs, "x"), view.width)?;
        let y = position(attr(attrs, "y"), view.height)?;
        let w = position(attr(attrs, "width"), view.width)?;
        let h = position(attr(attrs, "height"), view.height)?;
        if attr(attrs, "rx").is_empty() {
            rx = ry;
        }
        if attr(attrs, "ry").is_empty() {
            ry = rx;
        }
        return rounded(view, x, y, w, h, rx, ry);
    }
    let x = position(attr(attrs, "cx"), view.width)?;
    let y = position(attr(attrs, "cy"), view.height)?;
    if tag == "circle" {
        let axis = ((view.width * view.width + view.height * view.height) / 2.0).sqrt();
        rx = position(attr(attrs, "r"), axis)?;
        ry = rx;
    }
    rounded(view, x - rx, y - ry, rx * 2.0, ry * 2.0, rx, ry)
}

fn polygon(points: &str, view: &View) -> Option<Vec<Edge>> {
    let mut fields = Numbers::new(points);
    let mut edges = Vec::new();
    let first = transform(view, fields.point((0.0, 0.0))?);
    let mut last = first;
    let mut count = 1;
    while fields.peek().is_some() {
        if count >= 32_768 {
            return None;
        }
        let point = transform(view, fields.point((0.0, 0.0))?);
        line(&mut edges, last, point);
        last = point;
        count += 1;
    }
    line(&mut edges, last, first);
    if count >= 3 { Some(edges) } else { None }
}

fn span(coverage: &mut [u8], mut x: usize, end: usize) {
    while x < end {
        let i = x / 16;
        let next = end.min((i + 1) * 16);
        coverage[i] += (next - x) as u8;
        x = next;
    }
}

fn scanline(edges: &[Edge], y: f64, hits: &mut Vec<usize>, coverage: &mut [u8], even_odd: bool) {
    hits.clear();
    for &(a, b) in edges {
        if (a.1 <= y) != (b.1 <= y) {
            let t = (y - a.1) / (b.1 - a.1);
            let x = (a.0 + (b.0 - a.0) * t) * 16.0;
            let sub = (x.round() as usize).min(coverage.len() * 16);
            hits.push(sub * 2 + if a.1 < b.1 { 1 } else { 0 });
        }
    }
    hits.sort_unstable();
    let mut prev = 0;
    let mut winding = 0i32;
    for &hit in hits.as_slice() {
        let x = hit / 2;
        let inside = if even_odd { winding & 1 != 0 } else { winding != 0 };
        if inside {
            span(coverage, prev, x);
        }
        winding += if hit & 1 == 1 { 1 } else { -1 };
        prev = x;
    }
}

pub(super) fn draw(
    canvas: &mut Image,
    view: &View,
    tag: &str,
    attrs: &[(String, String)],
    paint: Paint,
    budget: &mut usize,
) -> Option<()> {
    let edges = match tag {
        "path" => outline(attr(attrs, "d"), view)?,
        "polygon" | "polyline" => polygon(attr(attrs, "points"), view)?,
        _ => shape(tag, attrs, view)?,
    };
    fill(canvas, &edges, paint, budget)
}

pub(super) fn fill(canvas: &mut Image, edges: &[Edge], paint: Paint, budget: &mut usize) -> Option<()> {
    let mut top = canvas.h;
    let mut bottom = 0usize;
    for &(a, b) in edges {
        top = top.min(a.1.min(b.1) as usize);
        bottom = bottom.max(a.1.max(b.1).ceil() as usize);
    }
    bottom = bottom.min(canvas.h);
    if top >= bottom || paint.color[3] == 0 {
        return Some(());
    }
    let cost = (bottom - top) * (canvas.w + edges.len()) * 4;
    if cost > *budget {
        return None;
    }
    *budget -= cost;
    let alpha = paint.color[3] as f64 * paint.fill_opacity * paint.opacity / 64.0;
    let mut coverage = vec![0u8; canvas.w];
    let mut hits = Vec::new();
    for y in top..bottom {
        for sub in 0..4 {
            let sample = y as f64 + (sub as f64 + 0.5) / 4.0;
            scanline(edges, sample, &mut hits, &mut coverage, paint.even_odd);
        }
        for x in 0..canvas.w {
            if coverage[x] != 0 {
                let a = (alpha * coverage[x] as f64).round() as u32;
                blend(canvas, x, y, &paint.color, a);
                coverage[x] = 0;
            }
        }
    }
    Some(())
}
