use anyhow::{Context, Result};
use f_suite_ui::terminal::layout::Rect;
use f_suite_ui::terminal::render::cell::{Cell, CellContent};
use f_suite_ui::terminal::{Frame, PackedRgba};
use image::{DynamicImage, ImageFormat};
use resvg::{tiny_skia, usvg};
use std::cell::{Cell as Slot, OnceCell};
use std::io::{Cursor, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, OnceLock};
use std::thread::JoinHandle;

/// Read just enough of a raster or SVG to reserve space before decoding it.
pub fn dimensions(data: &[u8]) -> Option<(u32, u32)> {
    if let Ok((w, h)) = image::ImageReader::new(Cursor::new(data))
        .with_guessed_format()
        .ok()?
        .into_dimensions()
    {
        return (w > 0 && h > 0 && w <= 8192 && h <= 8192).then_some((w, h));
    }
    let header = std::str::from_utf8(&data[..data.len().min(8192)]).ok()?;
    let svg = header.split_once("<svg")?.1.split_once('>')?.0;
    let tag = format!("<svg{}/>", svg.trim_end_matches('/'));
    let doc = roxmltree::Document::parse(&tag).ok()?;
    let root = doc.root_element();
    let px = |name| {
        root.attribute(name)?
            .trim_end_matches("px")
            .parse::<f32>()
            .ok()
    };
    let (w, h) = if let (Some(w), Some(h)) = (px("width"), px("height")) {
        (w, h)
    } else {
        let mut v = root
            .attribute("viewBox")?
            .split([',', ' ', '\t', '\n'])
            .filter(|n| !n.is_empty())
            .skip(2);
        (v.next()?.parse().ok()?, v.next()?.parse().ok()?)
    };
    (w >= 1.0 && h >= 1.0).then_some((w as u32, h as u32))
}

enum Artwork {
    Ready(DynamicImage),
    Deferred {
        bytes: Box<[u8]>,
        svg: Option<Box<usvg::Tree>>,
        pixels: OnceLock<Option<DynamicImage>>,
    },
}

pub struct Cover {
    artwork: Arc<Artwork>,
    pending: Option<(PathBuf, JoinHandle<()>)>,
    digest: blake3::Hash,
    views: [Placement; 2],
}
struct Placement {
    id: u32,
    grid: Slot<Option<(u16, u16)>>,
    png: OnceCell<Vec<u8>>,
}
impl Drop for Cover {
    fn drop(&mut self) {
        // Even a quick exit must finish the same atomic write as --inspect.
        if let Some((_, job)) = self.pending.take() {
            let _ = job.join();
        }
    }
}
impl Placement {
    fn new() -> Self {
        static NEXT: AtomicU32 = AtomicU32::new(0);
        let id = (std::process::id().wrapping_mul(257) + NEXT.fetch_add(1, Ordering::Relaxed))
            % 0xfffffe
            + 1;
        Self {
            id,
            grid: Slot::new(None),
            png: OnceCell::new(),
        }
    }
}
impl Drop for Placement {
    fn drop(&mut self) {
        if self.grid.get().is_some() {
            let mut out = std::io::stdout().lock();
            let _ = write!(out, "\x1b_Ga=d,d=I,i={},q=2;\x1b\\", self.id);
            let _ = out.flush();
        }
    }
}

fn write_png(image: &DynamicImage, mut out: impl Write + std::io::Seek) -> Result<()> {
    #[cfg(feature = "frankensuite")]
    if let Some(bytes) = crate::franken_codec::png(image) {
        out.write_all(&bytes)?;
        return Ok(());
    }
    image.write_to(&mut out, ImageFormat::Png)?;
    Ok(())
}

impl Cover {
    fn parse_svg(bytes: &[u8]) -> Option<usvg::Tree> {
        let mut options = usvg::Options::default();
        // An ebook's cover can embed its artwork without accessing host files.
        options.image_href_resolver.resolve_string = Box::new(|_, _| None);
        let raster = usvg::ImageHrefResolver::default_data_resolver();
        options.image_href_resolver.resolve_data = Box::new(move |mime, data, opts| {
            let size = image::ImageReader::new(Cursor::new(&*data))
                .with_guessed_format()
                .ok()?
                .into_dimensions()
                .ok()?;
            if u64::from(size.0) * u64::from(size.1) > 16_000_000 {
                return None;
            }
            raster(mime, data, opts)
        });
        if bytes.windows(5).any(|w| w == b"<text") {
            options.fontdb_mut().load_system_fonts();
        }
        usvg::Tree::from_data(bytes, &options).ok()
    }

    fn decode_image(bytes: &[u8], svg: Option<&usvg::Tree>) -> Option<DynamicImage> {
        let image = if image::guess_format(bytes).is_ok() {
            let mut reader = image::ImageReader::new(Cursor::new(bytes))
                .with_guessed_format()
                .ok()?;
            let mut limits = image::Limits::default();
            limits.max_image_width = Some(8192);
            limits.max_image_height = Some(8192);
            limits.max_alloc = Some(64 * 1024 * 1024);
            reader.limits(limits);
            #[cfg(feature = "frankensuite")]
            {
                crate::franken_codec::raster(bytes, reader.format()?)
                    .or_else(|| reader.decode().ok())?
            }
            #[cfg(not(feature = "frankensuite"))]
            {
                reader.decode().ok()?
            }
        } else {
            let parsed;
            let tree = if let Some(tree) = svg {
                tree
            } else {
                parsed = Self::parse_svg(bytes)?;
                &parsed
            };
            let render = || {
                let size = tree.size();
                let scale = (2400.0 / size.width().max(size.height())).min(1.0);
                let mut pix = tiny_skia::Pixmap::new(
                    (size.width() * scale).ceil().max(1.0) as u32,
                    (size.height() * scale).ceil().max(1.0) as u32,
                )?;
                pix.fill(tiny_skia::Color::WHITE);
                resvg::render(
                    tree,
                    tiny_skia::Transform::from_scale(scale, scale),
                    &mut pix.as_mut(),
                );
                Some(pix)
            };
            #[cfg(feature = "frankensuite")]
            let pix = crate::franken_codec::jpeg_canvas(tree).or_else(render)?;
            #[cfg(feature = "original")]
            let pix = crate::canvas::render(tree, |bytes, width, height| {
                let mut reader =
                    image::ImageReader::with_format(Cursor::new(bytes), ImageFormat::Jpeg);
                let mut limits = image::Limits::default();
                limits.max_image_width = Some(width);
                limits.max_image_height = Some(height);
                limits.max_alloc = Some(64 * 1024 * 1024);
                reader.limits(limits);
                let image = reader.decode().ok()?;
                if image.width() != width || image.height() != height {
                    return None;
                }
                Some(image.into_rgba8().into_raw())
            })
            .or_else(render)?;
            #[cfg(feature = "rsuite")]
            let pix = crate::canvas::render(tree, rsuite::jpeg_pixels).or_else(render)?;
            DynamicImage::ImageRgba8(image::RgbaImage::from_raw(
                pix.width(),
                pix.height(),
                pix.take(),
            )?)
        };
        Some(image)
    }

    pub fn decode(bytes: &[u8]) -> Option<Self> {
        Some(Self {
            artwork: Arc::new(Artwork::Ready(Self::decode_image(bytes, None)?)),
            pending: None,
            digest: blake3::hash(bytes),
            views: [Placement::new(), Placement::new()],
        })
    }

    // Only book covers can skip a decode. Illustration and shelf thumbnail
    // callers already need pixels. Cache hits must still validate the current
    // resource, since book fingerprints identify the text, not the artwork.
    pub fn deferred(bytes: Vec<u8>) -> Option<Self> {
        let svg = if let Ok(format) = image::guess_format(&bytes) {
            let (w, h) = image::ImageReader::with_format(Cursor::new(&bytes), format)
                .into_dimensions()
                .ok()?;
            if !(1..=8192).contains(&w) || !(1..=8192).contains(&h) {
                return None;
            }
            None
        } else {
            Some(Box::new(Self::parse_svg(&bytes)?))
        };
        Some(Self {
            digest: blake3::hash(&bytes),
            pending: None,
            artwork: Arc::new(Artwork::Deferred {
                // A validated SVG tree already owns all embedded resources.
                bytes: if svg.is_some() {
                    Box::default()
                } else {
                    bytes.into_boxed_slice()
                },
                svg,
                pixels: OnceLock::new(),
            }),
            views: [Placement::new(), Placement::new()],
        })
    }

    fn image(&self) -> Option<&DynamicImage> {
        Self::pixels(&self.artwork)
    }

    fn pixels(art: &Artwork) -> Option<&DynamicImage> {
        match art {
            Artwork::Ready(image) => Some(image),
            Artwork::Deferred { bytes, svg, pixels } => pixels
                .get_or_init(|| Self::decode_image(bytes, svg.as_deref()))
                .as_ref(),
        }
    }

    // Text-only interactive startup can lay out the first page while preparing
    // the shelf image. Other callers use the synchronous path below.
    pub fn prepare_thumbnail(&mut self, path: PathBuf) {
        let destination = path.clone();
        let art = Arc::clone(&self.artwork);
        if let Ok(handle) = std::thread::Builder::new().spawn(move || {
            let _ = Self::write_thumbnail(&art, &destination);
        }) {
            self.pending = Some((path, handle));
        }
    }
    pub fn cache_thumbnail(&self, path: &Path) -> Result<()> {
        if self.pending.as_ref().is_some_and(|(p, _)| p == path) {
            return Ok(());
        }
        Self::write_thumbnail(&self.artwork, path)
    }
    fn write_thumbnail(art: &Artwork, path: &Path) -> Result<()> {
        if path.is_file() {
            return Ok(());
        }
        let parent = path.parent().context("Missing cache directory")?;
        std::fs::create_dir_all(parent)?;
        let mut out = tempfile::NamedTempFile::new_in(parent)?;
        let image = Self::pixels(art).context("Cannot decode cover artwork")?;
        write_png(&image.thumbnail(170, 260), out.as_file_mut())?;
        out.persist(path)?;
        Ok(())
    }
    pub fn inline_supported() -> bool {
        let term = std::env::var("TERM").unwrap_or_default();
        std::env::var_os("TMUX").is_none()
            && std::env::var_os("STY").is_none()
            && !std::env::var_os("NO_COLOR").is_some_and(|v| !v.is_empty())
            && (matches!(term.as_str(), "xterm-ghostty" | "xterm-kitty")
                || std::env::var("TERM_PROGRAM").is_ok_and(|s| s == "ghostty" || s == "kitty"))
    }
    /// Upload each size once. The terminal backend places ordinary diffed
    /// cells, so a dialog, resize or focus-mode switch can cover or erase the art.
    pub fn draw(&self, f: &mut Frame, bounds: Rect, large: bool, bg: PackedRgba) -> bool {
        if !Self::inline_supported() || bounds.width == 0 || bounds.height == 0 {
            return false;
        }
        let Some(image) = self.image() else {
            return false;
        };
        let ratio = image.width() as f32 / image.height() as f32 * 2.0;
        let rows = bounds
            .height
            .min(MARKS.len() as u16)
            .min((bounds.width as f32 / ratio).ceil().max(1.0) as u16);
        let cols = bounds
            .width
            .min(MARKS.len() as u16)
            .min((rows as f32 * ratio).round().max(1.0) as u16);
        let view = &self.views[usize::from(large)];
        if view.grid.get() != Some((cols, rows)) {
            let mut out = std::io::stdout().lock();
            let result = (|| -> std::io::Result<()> {
                if view.grid.get().is_none() {
                    let png = view.png.get_or_init(|| {
                        let (w, h) = if large { (1800, 1800) } else { (256, 384) };
                        let resized;
                        let preview = if image.width() <= w && image.height() <= h {
                            image
                        } else {
                            resized = image.thumbnail(w.min(image.width()), h.min(image.height()));
                            &resized
                        };
                        let mut dst = Cursor::new(Vec::new());
                        if write_png(preview, &mut dst).is_err() {
                            return vec![];
                        }
                        dst.into_inner()
                    });
                    if png.is_empty() {
                        return Err(std::io::Error::other("Cannot encode cover preview"));
                    }
                    let data = crate::backend::encode_png(png);
                    let mut chunks = data.as_bytes().chunks(4096).peekable();
                    let mut first = true;
                    while let Some(chunk) = chunks.next() {
                        write!(out, "\x1b_G")?;
                        if first {
                            write!(out, "a=t,f=100,t=d,i={},q=2,", view.id)?;
                            first = false;
                        }
                        write!(out, "m={};", u8::from(chunks.peek().is_some()))?;
                        out.write_all(chunk)?;
                        out.write_all(b"\x1b\\")?;
                    }
                }
                write!(
                    out,
                    "\x1b_Ga=p,U=1,i={},p=1,c={cols},r={rows},q=2;\x1b\\",
                    view.id
                )?;
                out.flush()
            })();
            if result.is_err() {
                return false;
            }
            view.grid.set(Some((cols, rows)));
        }
        let ink = PackedRgba::rgb((view.id >> 16) as u8, (view.id >> 8) as u8, view.id as u8);
        let x = bounds.x + (bounds.width - cols) / 2;
        let y = bounds.y + (bounds.height - rows) / 2;
        for row in 0..rows {
            for col in 0..cols {
                let s = format!("\u{10eeee}{}{}", MARKS[row as usize], MARKS[col as usize]);
                let glyph = f.intern_with_width(&s, 1);
                f.buffer.set(
                    x + col,
                    y + row,
                    Cell::new(CellContent::from_grapheme(glyph))
                        .with_fg(ink)
                        .with_bg(bg),
                );
            }
        }
        true
    }

    pub fn open_desktop(&self) -> Result<()> {
        let dir = dirs::cache_dir()
            .context("No XDG cache directory")?
            .join("febookreader/covers");
        std::fs::create_dir_all(&dir)?;
        let dest = dir.join(format!("{}.png", self.digest.to_hex()));
        if !dest.is_file() {
            let mut temp = tempfile::NamedTempFile::new_in(&dir)?;
            write_png(
                self.image().context("Cannot decode cover artwork")?,
                temp.as_file_mut(),
            )?;
            match temp.persist_noclobber(&dest) {
                Ok(_) => {}
                Err(e) if e.error.kind() == std::io::ErrorKind::AlreadyExists => {}
                Err(e) => return Err(e.error.into()),
            }
        }
        let status = Command::new("gio")
            .arg("open")
            .arg(&dest)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .context("Launch the registered desktop image viewer with gio")?;
        anyhow::ensure!(
            status.success(),
            "Desktop image viewer failed to open {}",
            dest.display()
        );
        Ok(())
    }
}

// Row and column marks from the Kitty graphics protocol's Unicode 6 table.
// https://sw.kovidgoyal.net/kitty/graphics-protocol/#unicode-placeholders
const MARKS: &[char] = &[
    '\u{305}', '\u{30d}', '\u{30e}', '\u{310}', '\u{312}', '\u{33d}', '\u{33e}', '\u{33f}',
    '\u{346}', '\u{34a}', '\u{34b}', '\u{34c}', '\u{350}', '\u{351}', '\u{352}', '\u{357}',
    '\u{35b}', '\u{363}', '\u{364}', '\u{365}', '\u{366}', '\u{367}', '\u{368}', '\u{369}',
    '\u{36a}', '\u{36b}', '\u{36c}', '\u{36d}', '\u{36e}', '\u{36f}', '\u{483}', '\u{484}',
    '\u{485}', '\u{486}', '\u{487}', '\u{592}', '\u{593}', '\u{594}', '\u{595}', '\u{597}',
    '\u{598}', '\u{599}', '\u{59c}', '\u{59d}', '\u{59e}', '\u{59f}', '\u{5a0}', '\u{5a1}',
    '\u{5a8}', '\u{5a9}', '\u{5ab}', '\u{5ac}', '\u{5af}', '\u{5c4}', '\u{610}', '\u{611}',
    '\u{612}', '\u{613}', '\u{614}', '\u{615}', '\u{616}', '\u{617}', '\u{657}', '\u{658}',
    '\u{659}', '\u{65a}', '\u{65b}', '\u{65d}', '\u{65e}', '\u{6d6}', '\u{6d7}', '\u{6d8}',
    '\u{6d9}', '\u{6da}', '\u{6db}', '\u{6dc}', '\u{6df}', '\u{6e0}', '\u{6e1}', '\u{6e2}',
    '\u{6e4}', '\u{6e7}', '\u{6e8}', '\u{6eb}', '\u{6ec}', '\u{730}', '\u{732}', '\u{733}',
    '\u{735}', '\u{736}', '\u{73a}', '\u{73d}', '\u{73f}', '\u{740}', '\u{741}', '\u{743}',
    '\u{745}', '\u{747}', '\u{749}', '\u{74a}', '\u{7eb}', '\u{7ec}', '\u{7ed}', '\u{7ee}',
    '\u{7ef}', '\u{7f0}', '\u{7f1}', '\u{7f3}', '\u{816}', '\u{817}', '\u{818}', '\u{819}',
    '\u{81b}', '\u{81c}', '\u{81d}', '\u{81e}', '\u{81f}', '\u{820}', '\u{821}', '\u{822}',
    '\u{823}', '\u{825}', '\u{826}', '\u{827}', '\u{829}', '\u{82a}', '\u{82b}', '\u{82c}',
];

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(feature = "frankensuite")]
    #[test]
    fn oriented_jpeg_preserves_the_original_reader_dimensions() {
        let mut output = Cursor::new(Vec::new());
        DynamicImage::new_rgb8(16, 8)
            .write_to(&mut output, ImageFormat::Jpeg)
            .unwrap();
        let mut data = output.into_inner();
        assert!(crate::franken_codec::raster(&data, ImageFormat::Jpeg).is_some());
        // APP1 block with a single little-endian TIFF orientation tag (rotate 90°).
        let exif = b"\xff\xe1\x00\x22Exif\0\0II\x2a\0\x08\0\0\0\x01\0\x12\x01\x03\0\x01\0\0\0\x06\0\0\0\0\0\0\0";
        data.splice(2..2, exif.iter().copied());
        assert!(crate::franken_codec::raster(&data, ImageFormat::Jpeg).is_none());
        let cover = Cover::decode(&data).unwrap();
        let image = cover.image().unwrap();
        assert_eq!((image.width(), image.height()), (16, 8));
    }

    #[test]
    fn svg_cover_keeps_lettering_layer_and_publisher_dimensions() {
        let svg=br##"<svg xmlns="http://www.w3.org/2000/svg" width="140" height="210"><rect width="140" height="210" fill="#204020"/><path fill="#ffcc55" d="M20 40H120V60H20z"/></svg>"##;
        let cover = Cover::decode(svg).unwrap();
        let image = cover.image().unwrap().to_rgb8();
        assert_eq!(image.dimensions(), (140, 210));
        assert_eq!(image.get_pixel(70, 50).0, [255, 204, 85]);
        assert_eq!(image.get_pixel(70, 80).0, [32, 64, 32]);
        assert!(Cover::decode(b"broken image").is_none());

        {
            let dir = tempfile::tempdir().unwrap();
            let thumbnail = dir.path().join("shelf.png");
            cover.cache_thumbnail(&thumbnail).unwrap();
            let original = std::fs::read(&thumbnail).unwrap();
            let cached = Cover::deferred(svg.to_vec()).unwrap();
            assert_eq!(cached.digest, cover.digest);
            cached.cache_thumbnail(&thumbnail).unwrap();
            assert!(
                matches!(&*cached.artwork,Artwork::Deferred { pixels, .. } if pixels.get().is_none())
            );
            cached
                .cache_thumbnail(&dir.path().join("regenerated.png"))
                .unwrap();
            assert_eq!(
                std::fs::read(dir.path().join("regenerated.png")).unwrap(),
                original
            );
            assert_eq!(cached.image().unwrap().to_rgb8(), image);
            assert!(Cover::deferred(b"broken image".to_vec()).is_none());
        }
    }
}
