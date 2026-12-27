//! FrankenManim handles bounded JPEG and PNG images for the codec variant.
//! Retain the reader's original decoder for unsupported or larger rasters.
use fmn_codec::{CompressionLevel, JpegLimits, PngLimits};
use image::{DynamicImage, ImageFormat, RgbaImage};
use resvg::{tiny_skia::Pixmap, usvg::Tree};
use std::io::Cursor;

#[path = "../../rsuite/src/canvas.rs"]
mod canvas;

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

pub fn png(image: &DynamicImage) -> Option<Vec<u8>> {
    let rgba = image.as_rgba8()?;
    let (w, h) = rgba.dimensions();
    budget(w, h)?;
    Some(fmn_codec::encode_rgba8(
        w,
        h,
        rgba.as_raw(),
        CompressionLevel::Fast,
    ))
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
        let thumbnail = DynamicImage::ImageRgba8(rgba).thumbnail(170, 260);
        let encoded = png(&thumbnail).unwrap();
        let decoded = raster(&encoded, ImageFormat::Png).unwrap();
        assert_eq!(decoded.as_bytes(), thumbnail.as_bytes());
        assert_eq!(
            image::load_from_memory(&encoded).unwrap().as_bytes(),
            thumbnail.as_bytes()
        );
    }
}
