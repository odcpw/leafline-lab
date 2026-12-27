#![cfg(feature = "cover")]
#[path = "../../febookreader/src/canvas.rs"]
mod canvas;
use resvg::{
    tiny_skia::{Color, Pixmap, Transform},
    usvg::{Options, Tree},
};
use std::io::{Cursor, Read};

#[test]
fn cover_retains_all_overlay_pixels() {
    let mut book = zip::ZipArchive::new(Cursor::new(include_bytes!(
        "../../../assets/the-wind-in-the-willows.epub"
    )))
    .unwrap();
    let mut svg = Vec::new();
    book.by_name("epub/images/cover.svg")
        .unwrap()
        .read_to_end(&mut svg)
        .unwrap();
    let mut options = Options::default();
    options.image_href_resolver.resolve_string = Box::new(|_, _| None);
    let tree = Tree::from_data(&svg, &options).unwrap();
    let canvas =
        canvas::render(&tree, rsuite::jpeg_pixels).expect("expected a full-page JPEG background");
    let mut reference = Pixmap::new(canvas.width(), canvas.height()).unwrap();
    reference.fill(Color::WHITE);
    resvg::render(&tree, Transform::identity(), &mut reference.as_mut());
    assert!(canvas.data() == reference.data(), "SVG pixels changed");
}
