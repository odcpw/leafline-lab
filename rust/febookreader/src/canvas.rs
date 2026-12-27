//! Some EPUBs put a full-page JPEG under vector lettering. When the first
//! layer is opaque and untransformed, use the decoded pixels as the canvas.
//! Keep the general renderer for all other SVGs, and for every overlay.
use resvg::{
    tiny_skia::{IntSize, Pixmap, Transform},
    usvg::{ImageKind, Node, Tree},
};
pub(crate) fn render(
    tree: &Tree,
    decode: impl FnOnce(&[u8], u32, u32) -> Option<Vec<u8>>,
) -> Option<Pixmap> {
    let size = tree.size();
    let (width, height) = (size.width(), size.height());
    if width > 2400.0 || height > 2400.0 || width.fract() != 0.0 || height.fract() != 0.0 {
        return None;
    }
    let (mut first, rest) = tree.root().children().split_first()?;
    // usvg represents even a native-size image using a placement group.
    while let Node::Group(group) = first {
        if group.should_isolate() || group.transform() != Transform::identity() {
            return None;
        }
        let [child] = group.children() else {
            return None;
        };
        first = child;
    }
    let Node::Image(image) = first else {
        return None;
    };
    if !image.is_visible() || image.abs_transform() != Transform::identity() || image.size() != size
    {
        return None;
    }
    let ImageKind::JPEG(data) = image.kind() else {
        return None;
    };

    let pixels = decode(data.as_slice(), width as u32, height as u32)?;
    // Be conservative if the decoder recovered only a partial image.
    if pixels.as_chunks::<4>().0.iter().fold(255, |a, p| a & p[3]) != 255 {
        return None;
    }
    let mut canvas = Pixmap::from_vec(pixels, IntSize::from_wh(width as u32, height as u32)?)?;
    for overlay in rest {
        // render_node translates to the layer's origin. Undo that translation
        // so every overlay lands at the original document coordinates.
        let bounds = overlay.abs_layer_bounding_box()?;
        let origin = Transform::from_translate(bounds.x(), bounds.y());
        resvg::render_node(overlay, origin, &mut canvas.as_mut())?;
    }
    Some(canvas)
}
