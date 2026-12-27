#[cfg(not(any(feature = "rsuite", feature = "original", feature = "frankensuite")))]
compile_error!("Enable exactly one of rsuite, original or frankensuite");
#[cfg(any(
    all(feature = "general", feature = "rsuite"),
    all(feature = "original", feature = "frankensuite")
))]
compile_error!("Build each reader separately with --no-default-features");
#[cfg(feature = "general")]
mod backend;
#[cfg(feature = "rsuite")]
use rsuite as backend;

mod actions;
mod app;
mod book;
mod canvas;
mod cover;
mod flow;
#[cfg(feature = "frankensuite")]
mod franken_codec;
#[cfg(feature = "frankensuite")]
mod frankensearch;
mod panel;
mod shelf;
mod store;
mod theme;
mod ui;

use anyhow::{Context, Result, ensure};
use app::Reader;
use book::{Book, SAMPLE};
use clap::Parser;
use std::io::IsTerminal;
use std::path::PathBuf;
use store::Store;

#[derive(Parser)]
#[command(
    name = "febookreader",
    version,
    about = "Leafline — an offline, keyboard-first ebook reader"
)]
struct Args {
    /// Open a DRM-free EPUB or UTF-8 text file. With no file, resume the last book.
    book: Option<PathBuf>,
    /// Start in the bookshelf.
    #[arg(long)]
    library: bool,
    /// Print local EPUB/TXT metadata and a cached thumbnail as JSON without opening the reader.
    #[arg(long, requires = "book", conflicts_with = "library")]
    inspect: bool,
}
fn main() -> Result<()> {
    let args = Args::parse();
    if args.inspect {
        let file = app::file_key(args.book.as_ref().context("Choose a book to inspect")?)?;
        ensure!(PathBuf::from(&file).is_file(), "Choose a regular book file");
        let book = Book::open(&file)?;
        let cover = book
            .cover
            .as_ref()
            .and_then(|c| {
                let path = store::thumbnail(&book.fingerprint())?;
                c.cache_thumbnail(&path).ok()?;
                Some(path)
            })
            .unwrap_or_default();
        println!(
            "{}",
            serde_json::json!({"title":book.title,"author":book.author,"description":book.description,"cover_path":cover})
        );
        return Ok(());
    }
    ensure!(
        std::io::stdin().is_terminal() && std::io::stdout().is_terminal(),
        "Open febookreader in a terminal"
    );
    let root = dirs::data_local_dir()
        .context("Cannot locate the XDG data directory")?
        .join("febookreader");
    let db = Store::open(&root.join("library.db")).context("Open the Leafline library")?;
    let explicit = args.book.is_some();
    let mut key = match args.book {
        Some(path) => app::file_key(&path)?,
        None => db
            .shelf()?
            .first()
            .map(|r| r.path.clone())
            .unwrap_or_else(|| SAMPLE.into()),
    };
    let mut warning = String::new();
    let book = match Book::interactive(&key) {
        Ok(book) => book,
        Err(e) if !explicit && key != SAMPLE => {
            warning = format!("Could not resume book · {e:#}");
            key = SAMPLE.into();
            Book::interactive(SAMPLE)?
        }
        Err(e) => return Err(e),
    };
    let mut app = Reader::new(db, key, book)?;
    if args.library || !warning.is_empty() {
        app.show_library()?;
    }
    app.note = warning;
    let reader = f_suite_ui::terminal::App::fullscreen(app).with_mouse();
    // Page turns are event driven. The default 16 ms animation budget can
    // expire between a Kitty upload and the cells that make it visible,
    // deferring presentation until the next input poll. This is a deadline,
    // not a sleep: finished frames are presented immediately.
    #[cfg(feature = "frankensuite")]
    let reader = reader.with_budget(
        f_suite_ui::terminal::render::budget::FrameBudgetConfig::strict(
            std::time::Duration::from_secs(1),
        ),
    );
    reader.run()?;
    Ok(())
}
