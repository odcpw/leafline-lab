//! Reuse the same JPEG decoder and RGBA format as resvg.
use std::io::Cursor;
use zune_jpeg::{
    JpegDecoder,
    zune_core::{colorspace::ColorSpace, options::DecoderOptions},
};

pub fn jpeg_pixels(data: &[u8], width: u32, height: u32) -> Option<Vec<u8>> {
    let options = DecoderOptions::default().jpeg_set_out_colorspace(ColorSpace::RGBA);
    let mut decoder = JpegDecoder::new_with_options(Cursor::new(data), options);
    decoder.decode_headers().ok()?;
    let info = decoder.info()?;
    if decoder.output_colorspace()? != ColorSpace::RGBA
        || u32::from(info.width) != width
        || u32::from(info.height) != height
    {
        return None;
    }
    decoder.decode().ok()
}
