//! In-memory cover and illustration thumbnails. No paths, fonts or external
//! resources are resolved here. Decoders return straight-alpha RGBA pixels.

mod gif;
mod png;
mod svg;

const MAX_BYTES: usize = 67_108_864;

struct Image {
    w: usize,
    h: usize,
    pixels: Vec<u8>,
}

fn valid_size(w: usize, h: usize) -> bool {
    w > 0 && h > 0 && w <= 8192 && h <= 8192 && w * h <= 16_000_000
}

fn raster(bytes: &[u8]) -> Option<Image> {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        png::decode(bytes)
    } else if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        gif::decode(bytes)
    } else if bytes.starts_with(b"\xff\xd8") {
        let (w, h, pixels) = crate::jpeg::decode(bytes).ok()?;
        if !valid_size(w, h) || pixels.len() != 4 * w * h {
            return None;
        }
        Some(Image { w, h, pixels })
    } else {
        None
    }
}

/// Fit into the requested rectangle, rounding the shorter side to the nearest
/// pixel. As with the shelf thumbnail, a small source may be enlarged.
pub fn thumbnail(bytes: &[u8], width: usize, height: usize) -> Result<Vec<u8>, String> {
    if !valid_size(width, height) || bytes.len() > MAX_BYTES {
        return Err(String::from("Image exceeds size limits or has empty bounds"));
    }
    let picture =
        if bytes.starts_with(b"\x89PNG") || bytes.starts_with(b"\xff\xd8") || bytes.starts_with(b"GIF") {
            raster(bytes)
        } else {
            svg::decode(bytes)
        };
    let image = picture.ok_or(String::from(
        "Invalid or unsupported image (PNG, JPEG, GIF or static SVG expected)",
    ))?;
    let (w, h) = if width * image.h <= height * image.w {
        (width, ((width * image.h + image.w / 2) / image.w).max(1))
    } else {
        (((height * image.w + image.h / 2) / image.h).max(1), height)
    };
    if w == image.w && h == image.h {
        Ok(png::encode(&image))
    } else {
        Ok(png::encode(&scale(&image, w, h)))
    }
}

// Return a pair of pixel centers and the fraction between them, in 1/256ths.
fn centers(i: usize, src: usize, dst: usize) -> (usize, usize, u32) {
    let center = (((2 * i + 1) * src) as u64 * 128 / dst as u64) as usize;
    let p = center.saturating_sub(128);
    (p / 256, (p / 256 + 1).min(src - 1), (p % 256) as u32)
}

fn scale(src: &Image, w: usize, h: usize) -> Image {
    let mut pixels = Vec::with_capacity(4 * w * h);
    if w <= src.w && h <= src.h {
        // Fast thumbnail: assign each source pixel to exactly one output
        // cell. The 16 MP bound leaves room for rounding in a u32 sum.
        let mut top = 0;
        for y in 0..h {
            let bottom = ((y + 1) * src.h + h - 1) / h;
            let mut left = 0;
            for x in 0..w {
                let right = ((x + 1) * src.w + w - 1) / w;
                let n = ((bottom - top) * (right - left)) as u32;
                let mut sum = [n / 2; 4];
                for row in top..bottom {
                    let first = 4 * (row * src.w + left);
                    let end = 4 * (row * src.w + right);
                    use std::simd::Simd;
                    let mut rest = &src.pixels[first..end];
                    while let Some((group, tail)) = rest.split_first_chunk::<32>() {
                        let bytes = Simd::<u8,32>::from_array(*group);
                        let a = bytes.extract::<0,16>().cast::<u16>() + bytes.extract::<16,16>().cast::<u16>();
                        let b = a.extract::<0,8>() + a.extract::<8,8>();
                        let c = (b.extract::<0,4>() + b.extract::<4,4>()).to_array();
                        for k in 0..4 {
                            sum[k] += c[k] as u32;
                        }
                        rest = tail;
                    }
                    for p in rest.chunks(4) {
                        for k in 0..4 {
                            sum[k] += p[k] as u32;
                        }
                    }
                }
                for k in 0..4 {
                    pixels.push((sum[k] / n) as u8);
                }
                left = right;
            }
            top = bottom;
        }
    } else {
        for y in 0..h {
            let (a, b, v) = centers(y, src.h, h);
            for x in 0..w {
                let (i, j, u) = centers(x, src.w, w);
                let tl = 4 * (a * src.w + i);
                let tr = 4 * (a * src.w + j);
                let bl = 4 * (b * src.w + i);
                let br = 4 * (b * src.w + j);
                for k in 0..4 {
                    let p = (256 - u) * src.pixels[tl + k] as u32 + u * src.pixels[tr + k] as u32;
                    let q = (256 - u) * src.pixels[bl + k] as u32 + u * src.pixels[br + k] as u32;
                    pixels.push((((256 - v) * p + v * q + 32768) >> 16) as u8);
                }
            }
        }
    }
    Image { w, h, pixels }
}
