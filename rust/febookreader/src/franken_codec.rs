//! FrankenManim handles bounded JPEG and PNG images for the codec variant.
//! Retain the reader's original decoder for unsupported or larger rasters.
use fmn_codec::{CompressionLevel, JpegLimits, PngLimits};
use image::{DynamicImage, ImageFormat, RgbaImage};
use resvg::{tiny_skia::Pixmap, usvg::Tree};
use std::io::Cursor;

use crate::canvas;

// Leave room for the decoder's coefficient and sample planes as well as
// output pixels. The reader already bounds compressed EPUB members at 8 MiB.
const MAX_PIXELS: u64 = 3_200_000;
fn budget(width: u32, height: u32) -> Option<u64> {
    if !(1..=8192).contains(&width) || !(1..=8192).contains(&height) {
        return None;
    }
    let padded = u64::from(width.next_multiple_of(16)) * u64::from(height.next_multiple_of(16));
    (padded <= MAX_PIXELS).then_some(u64::from(width) * u64::from(height))
}

fn jpeg(data: &[u8], width: u32, height: u32) -> Option<Vec<u8>> {
    let max_pixels = budget(width, height)?;
    let decoded = fmn_codec::decode_jpeg(data, &JpegLimits { max_pixels }).ok()?;
    // The original path leaves EXIF orientation unapplied. Return to it
    // whenever the alternate decoder performed a rotation or reflection.
    (decoded.orientation == 1 && (decoded.width, decoded.height) == (width, height))
        .then_some(decoded.rgba)
}

pub fn jpeg_canvas(tree: &Tree) -> Option<Pixmap> {
    canvas::render(tree, jpeg)
}

pub fn raster(data: &[u8], format: ImageFormat) -> Option<DynamicImage> {
    if !matches!(format, ImageFormat::Jpeg | ImageFormat::Png) {
        return None;
    }
    let (w, h) = image::ImageReader::with_format(Cursor::new(data), format)
        .into_dimensions()
        .ok()?;
    let max_pixels = budget(w, h)?;
    let pixels = match format {
        ImageFormat::Jpeg => jpeg(data, w, h)?,
        // Retain the original 16-bit path rather than quantizing the input.
        ImageFormat::Png if *data.get(24)? <= 8 => {
            let decoded = fmn_codec::decode_png(
                data,
                &PngLimits {
                    max_pixels,
                    max_chunks: 4096,
                },
            )
            .ok()?;
            if (decoded.width, decoded.height) != (w, h) {
                return None;
            }
            decoded.rgba
        }
        _ => return None,
    };
    Some(DynamicImage::ImageRgba8(RgbaImage::from_raw(w, h, pixels)?))
}

fn chunk(out: &mut Vec<u8>, tag: &[u8; 4], bytes: &[u8]) {
    out.extend_from_slice(&(bytes.len() as u32).to_be_bytes());
    let start = out.len();
    out.extend_from_slice(tag);
    out.extend_from_slice(bytes);
    out.extend_from_slice(&fmn_codec::checksum::crc32(&out[start..]).to_be_bytes());
}

// The canonical RGBA encoder scores five filters per row. Opaque previews
// can use RGB8 and PNG's Up filter with the same FrankenManim DEFLATE engine.
fn opaque_png(w: u32, h: u32, rgba: &[u8]) -> Vec<u8> {
    let stride = w as usize * 4;
    let mut rows = Vec::with_capacity((w as usize * 3 + 1) * h as usize);
    rows.push(0);
    for pixel in rgba[..stride].chunks_exact(4) {
        rows.extend_from_slice(&pixel[..3]);
    }
    for (row, above) in rgba[stride..]
        .chunks_exact(stride)
        .zip(rgba.chunks_exact(stride))
    {
        rows.push(2);
        for (p, up) in row.chunks_exact(4).zip(above.chunks_exact(4)) {
            rows.extend_from_slice(&[
                p[0].wrapping_sub(up[0]),
                p[1].wrapping_sub(up[1]),
                p[2].wrapping_sub(up[2]),
            ]);
        }
    }
    let compressed = fmn_codec::zlib_compress(&rows, CompressionLevel::Fast);
    let mut out = Vec::with_capacity(compressed.len() + 86);
    out.extend_from_slice(b"\x89PNG\r\n\x1a\n");
    let mut header = [0; 13];
    header[..4].copy_from_slice(&w.to_be_bytes());
    header[4..8].copy_from_slice(&h.to_be_bytes());
    header[8..10].copy_from_slice(&[8, 2]);
    chunk(&mut out, b"IHDR", &header);
    chunk(&mut out, b"sRGB", &[0]);
    chunk(&mut out, b"gAMA", &45455u32.to_be_bytes());
    chunk(&mut out, b"IDAT", &compressed);
    chunk(&mut out, b"IEND", &[]);
    out
}

pub fn png(image: &DynamicImage) -> Option<Vec<u8>> {
    let rgba = image.as_rgba8()?;
    let (w, h) = rgba.dimensions();
    let pixels = budget(w, h)? as usize;
    let bytes = &rgba.as_raw()[..pixels * 4];
    Some(if bytes.chunks_exact(4).all(|p| p[3] == 255) {
        opaque_png(w, h, bytes)
    } else {
        fmn_codec::encode_rgba8(w, h, bytes, CompressionLevel::Fast)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;

    #[test]
    fn bundled_jpeg_uses_the_canvas_and_png_path() {
        let mut archive = zip::ZipArchive::new(Cursor::new(include_bytes!(
            "../../../assets/the-wind-in-the-willows.epub"
        )))
        .unwrap();
        let mut svg = Vec::new();
        archive
            .by_name("epub/images/cover.svg")
            .unwrap()
            .read_to_end(&mut svg)
            .unwrap();
        let mut options = resvg::usvg::Options::default();
        options.image_href_resolver.resolve_string = Box::new(|_, _| None);
        let tree = Tree::from_data(&svg, &options).unwrap();
        let pixmap = jpeg_canvas(&tree).unwrap();
        let rgba = RgbaImage::from_raw(pixmap.width(), pixmap.height(), pixmap.take()).unwrap();
        let mut thumbnail = DynamicImage::ImageRgba8(rgba).thumbnail(170, 260);
        for alpha in [255, 128] {
            thumbnail.as_mut_rgba8().unwrap().get_pixel_mut(0, 0)[3] = alpha;
            let encoded = png(&thumbnail).unwrap();
            let decoded = raster(&encoded, ImageFormat::Png).unwrap();
            assert_eq!(decoded.as_bytes(), thumbnail.as_bytes());
            assert_eq!(
                image::load_from_memory(&encoded)
                    .unwrap()
                    .into_rgba8()
                    .as_raw(),
                thumbnail.as_bytes()
            );
        }
    }
}
