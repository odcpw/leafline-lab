//! Interactive owner. The caller sets raw mode on the private PTY; the Rattle
//! Linux ABI has TCGETS, but no TCSETS. Every command still runs in this binary.
use crate::catalog::{self, OpenBook, SAMPLE};
use crate::input::{Input, Key};
use crate::model::{Action, Library, Mode, Position, Screen};
use crate::{control, folders, preview, store, ui};
use std::env;
use std::io::{self, IsTerminal, Read, Write};

const ENTER: &str = "\x1b[?1049h\x1b[?25l\x1b[?2004h\x1b[2J\x1b[H";
const LEAVE: &str = "\x1b[0m\x1b[?2004l\x1b[?25h\x1b[?1049l";

fn size(name: &str, min: usize, max: usize, default: usize) -> usize {
    let Ok(v) = env::var(name) else {
        return default;
    };
    v.parse::<usize>().unwrap_or(default).max(min).min(max)
}

fn output(text: &str) -> Result<(), String> {
    let mut stdout = io::stdout();
    stdout
        .write_all(text.as_bytes())
        .map_err(|_| "Terminal output failed".to_string())?;
    stdout
        .flush()
        .map_err(|_| "Terminal flush failed".to_string())
}

struct Reader {
    lib: Library,
    dir: String,
    idx: usize,
    opened: OpenBook,
    screen: Screen,
    preview: String,
}

impl Reader {
    fn initial(explicit: Option<String>, shelf: bool) -> Result<Reader, String> {
        let dir = catalog::directory(false)?;
        let mut lib = store::load(&dir)?;
        let mut warning = String::new();
        let mut path = if let Some(p) = &explicit {
            catalog::canonical(p)?
        } else if !lib.last.is_empty() {
            lib.last.clone()
        } else {
            SAMPLE.to_string()
        };
        let opened = match catalog::open(&path) {
            Ok(value) => value,
            Err(e) if explicit.is_none() && path != SAMPLE => {
                warning = format!("Could not resume: {e}");
                path = SAMPLE.to_string();
                catalog::open(&path)?
            }
            Err(e) => return Err(e),
        };
        let idx = store::attach(&mut lib, &path, &opened.book);
        let pos = catalog::clamp(&opened.book, lib.entries[idx].pos);
        if !lib.watched.is_empty() {
            folders::scan(&mut lib);
        }
        let mut screen = Screen::new(
            pos,
            size("COLUMNS", 20, 512, 124),
            size("LINES", 8, 256, 37),
        );
        if shelf || !warning.is_empty() {
            control::key(&mut screen, &mut lib, idx, &opened.book, "l");
            screen.message = warning;
        }
        if let Err(e) = catalog::thumbnail(&opened) {
            screen.message = format!("Cover: {e}");
        }
        Ok(Reader {
            dir,
            lib,
            idx,
            opened,
            screen,
            preview: String::new(),
        })
    }

    fn save(&mut self) -> Result<(), String> {
        let current = &mut self.lib.entries[self.idx];
        current.pos = self.screen.pos;
        current.percent = control::percentage(&self.screen, &self.opened.book, &self.lib.settings);
        store::save(&self.dir, &self.lib)
    }

    fn change(&mut self, path: &str, jump: Option<Position>) -> Result<(), String> {
        let p = catalog::canonical(path)?;
        if std::fs::symlink_metadata(p.as_str()).map(|m| m.is_dir()).unwrap_or(false) {
            return folders::browse(&mut self.screen, &self.lib, &p);
        }
        let book = catalog::open(&p)?;
        self.save()?;
        self.idx = store::attach(&mut self.lib, &p, &book.book);
        let pos = jump.unwrap_or(self.lib.entries[self.idx].pos);
        self.screen = Screen::new(
            catalog::clamp(&book.book, pos),
            self.screen.width,
            self.screen.height,
        );
        self.opened = book;
        if let Err(e) = catalog::thumbnail(&self.opened) {
            self.screen.message = format!("Cover: {e}");
        }
        Ok(())
    }

    fn picture(&mut self, illustration: Option<usize>) -> Result<(), String> {
        if self.screen.mode == Mode::Cover {
            self.screen.mode = Mode::Read;
        }
        self.preview = preview::display(&self.opened, &self.screen, illustration)?;
        Ok(())
    }

    fn handle(&mut self, event: Key) -> Result<bool, String> {
        if let Key::Named(k) = &event {
            if k == "Ctrl+Q" || k == "Ctrl+C" {
                return Ok(false);
            }
            if !self.preview.is_empty() {
                if k == "Esc" || k == "q" || k == "Enter" || k == "v" || k == "i" {
                    self.preview.clear();
                    output(preview::CLEAR)?;
                }
                return Ok(true);
            }
        }
        let action = match event {
            Key::Named(k) => control::key(
                &mut self.screen,
                &mut self.lib,
                self.idx,
                &self.opened.book,
                &k,
            ),
            Key::Paste(text) => control::paste(
                &mut self.screen,
                &mut self.lib,
                self.idx,
                &self.opened.book,
                &text,
            ),
        };
        let result = match action {
            Action::Continue => Ok(()),
            Action::Quit => return Ok(false),
            Action::Open(path) => self.change(&path, None),
            Action::Browse(path) => {
                let path = if path.is_empty() {
                    let current = &self.lib.entries[self.idx].path;
                    current.rsplit_once('/').map(|v| if v.0.is_empty() { "/" } else { v.0 })
                        .unwrap_or(".").to_string()
                } else {
                    path
                };
                folders::browse(&mut self.screen, &self.lib, &path)
            }
            Action::Watch => {
                folders::toggle(&mut self.screen, &mut self.lib);
                Ok(())
            }
            Action::Rescan => {
                let message = folders::scan(&mut self.lib);
                control::refresh(&mut self.screen, &self.lib, self.idx, &self.opened.book);
                self.screen.message = message;
                Ok(())
            }
            Action::Jump(path, pos) => self.change(&path, Some(pos)),
            Action::Cover => self.picture(None),
            Action::Illustration(index) => self.picture(Some(index)),
            Action::AllSearch(q) => {
                let (items, skipped) =
                    catalog::all_search(&self.lib, self.idx, &self.opened.book, &q);
                self.screen.items = items;
                self.screen.selected = 0;
                if skipped > 0 {
                    self.screen.message = format!("{skipped} unavailable books");
                }
                Ok(())
            }
        };
        if let Err(message) = result {
            self.screen.message = message;
        }
        Ok(true)
    }

    fn measure(&mut self) {
        let mut size = [0u8; 8];
        if std::os::linux::ioctl_tiocgwinsz(1, 0x5413, &mut size) == 0 {
            let rows = u16::from_le_bytes([size[0], size[1]]) as usize;
            let cols = u16::from_le_bytes([size[2], size[3]]) as usize;
            if rows > 0 && cols > 0 {
                self.screen.width = cols.clamp(20, 512);
                self.screen.height = rows.clamp(8, 256);
            }
        }
    }

    fn interact(&mut self) -> Result<(), String> {
        let mut bytes = [0u8; 4096];
        let mut decoder = Input::default();
        let mut input = io::stdin();
        self.measure();
        loop {
            if self.preview.is_empty() {
                output(&ui::render(
                    &self.screen,
                    &self.lib,
                    self.idx,
                    &self.opened.book,
                ))?;
            } else {
                output(&self.preview)?;
            }
            let count = input
                .read(&mut bytes)
                .map_err(|_| "Terminal input failed".to_string())?;
            if count == 0 {
                return Ok(());
            }
            self.measure();
            for key in decoder.feed(&bytes[..count]) {
                if !self.handle(key)? {
                    return Ok(());
                }
            }
        }
    }
}

pub fn run() -> Result<(), String> {
    let mut file = None;
    let mut inspect = false;
    let mut library = false;
    let mut options = true;
    for raw in env::args_os().skip(1) {
        let arg = raw
            .into_string()
            .map_err(|_| "Filename is not UTF-8".to_string())?;
        if options && arg.starts_with('-') {
            match arg.as_str() {
                "--" => options = false,
                "--inspect" if !inspect => inspect = true,
                "--library" if !library => library = true,
                "-h" | "--help" => {
                    println!(
                        "rebookreader [--library] [BOOK] | --inspect BOOK\nLocal UTF-8 TXT and EPUB reader. Use a raw PTY for interactive reading."
                    );
                    return Ok(());
                }
                "-V" | "--version" => {
                    println!("rebookreader 0.1.0 (Rattle)");
                    return Ok(());
                }
                _ => return Err(format!("Unknown or repeated option: {arg}")),
            }
        } else if file.is_some() {
            return Err("Choose only one book".to_string());
        } else {
            file = Some(arg);
        }
    }
    if inspect {
        if library {
            return Err("--inspect cannot be combined with --library".to_string());
        }
        let Some(path) = file else {
            return Err("Choose a book to inspect".to_string());
        };
        return catalog::inspect(&path);
    }
    if !io::stdin().is_terminal() || !io::stdout().is_terminal() {
        return Err("Open rebookreader in a terminal".to_string());
    }
    let mut reader = Reader::initial(file, library)?;
    output(ENTER)?;
    let result = reader.interact();
    if !reader.preview.is_empty() {
        let _ = output(preview::CLEAR);
    }
    let restored = output(LEAVE);
    reader.save()?;
    result?;
    restored
}
