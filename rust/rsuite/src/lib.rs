//! Leafline's read-only EPUB primitives and Unicode literal matcher.
#![forbid(unsafe_code)]
#![feature(portable_simd)]

mod archive;
mod codec;
mod text;

pub use archive::{Archive, Member};
pub use codec::{decode_bytes, decode_image, decode_uri, encode_png, encode_word};
pub use text::{Hit, Literal, gutenberg, strip_tags, weak_id};

pub fn literal(query: &str) -> Option<Literal> {
    Literal::new(query)
}

#[cfg(feature = "cover")]
mod canvas;
#[cfg(feature = "cover")]
mod cover;
#[cfg(feature = "cover")]
pub use cover::jpeg_canvas;
