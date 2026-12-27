// Common Rattle Rust-dialect data model. Offsets into UTF-8 prose are bytes, not cells.
#[derive(Clone, Copy, Default, PartialEq, Eq, Debug)]
pub struct Position {
    pub chapter: usize,
    pub block: usize,
    pub byte: usize,
}
#[derive(Default)]
pub struct Block {
    pub text: String,
    pub heading: bool,
    pub emphasis: Vec<(usize, usize, bool)>,
}
#[derive(Default)]
pub struct Figure {
    pub block: usize,
    pub byte: usize,
    pub alt: String,
    pub path: String,
}
#[derive(Default)]
pub struct Chapter {
    pub title: String,
    pub blocks: Vec<Block>,
    pub images: Vec<Figure>,
}
#[derive(Default)]
pub struct Book {
    pub title: String,
    pub author: String,
    pub description: String,
    pub chapters: Vec<Chapter>,
    pub toc: Vec<(String, Position)>,
    pub start: Position,
    pub cover: String,
}
#[derive(Clone, Copy)]
pub struct Settings {
    pub width: usize,
    pub margin: usize,
    pub indent: usize,
    pub gap: usize,
    pub spacing: usize,
    pub theme: usize,
    pub focus: bool,
}
impl Default for Settings {
    fn default() -> Self {
        Settings {
            width: 72,
            margin: 3,
            indent: 0,
            gap: 1,
            spacing: 0,
            theme: 0,
            focus: false,
        }
    }
}
#[derive(Clone, Default)]
pub struct Mark {
    pub pos: Position,
    pub text: String,
    pub note: String,
}
