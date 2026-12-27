//! Baseline adapters exposing the original reader's library calls.
use base64::{Engine, engine::general_purpose::STANDARD};
use percent_encoding::{NON_ALPHANUMERIC, percent_decode_str, utf8_percent_encode};
use regex::{Regex, RegexBuilder};
use std::{borrow::Cow, sync::LazyLock};
pub use zip::ZipArchive as Archive;

pub fn literal(query: &str) -> Option<Regex> {
    RegexBuilder::new(&regex::escape(query))
        .case_insensitive(true)
        .build()
        .ok()
}

pub fn weak_id(value: &str) -> bool {
    static ID: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"^(?:[a-z]{2,10}[0-9]{2,6}|[a-fA-F0-9]{32,64}|(?i:pg[0-9]+))$").unwrap()
    });
    ID.is_match(value)
}

pub fn strip_tags(name: &str) -> Cow<'_, str> {
    static TAGS: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(
            r"(?i)(?:\s*[\[(](?:pg|project gutenberg|epub|txt|v\d+(?:\.\d+)*|retail)[\])])+$",
        )
        .unwrap()
    });
    TAGS.replace(name, "")
}

pub fn gutenberg(line: &str) -> Option<(&str, &str)> {
    static HEADER: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(
            r"(?i)^(?:the )?project gutenberg (?:e-?book|e-?text) of (.+?),\s+by\s+(.+?)(?:\s+\(#.*)?$",
        ).unwrap()
    });
    let m = HEADER.captures(line)?;
    Some((m.get(1)?.as_str(), m.get(2)?.as_str()))
}

pub fn encode_png(png: &[u8]) -> String {
    STANDARD.encode(png)
}

pub fn decode_image(data: &str) -> Option<Vec<u8>> {
    let data: Vec<_> = data.bytes().filter(|b| !b.is_ascii_whitespace()).collect();
    STANDARD.decode(data).ok()
}

pub fn encode_word(word: &str) -> impl std::fmt::Display {
    utf8_percent_encode(word, NON_ALPHANUMERIC)
}

pub fn decode_uri(path: &str) -> Option<Cow<'_, str>> {
    percent_decode_str(path).decode_utf8().ok()
}

pub fn decode_bytes(data: &str) -> Vec<u8> {
    percent_decode_str(data).collect()
}
