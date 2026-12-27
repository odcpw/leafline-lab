//! Check the boundaries where a different byte offset or decoded byte would
//! break a saved position, member lookup, or image.
use base64::{Engine, engine::general_purpose::STANDARD};
use percent_encoding::{NON_ALPHANUMERIC, percent_decode_str, utf8_percent_encode};
use rsuite::{Archive, decode_bytes, decode_image, decode_uri, encode_png, encode_word, literal};
use std::io::{Cursor, Read};

#[test]
fn find_offsets_across_simd_and_utf8_boundaries() {
    for query in [
        "K", "sk", "kKkS", "xſ", "ς", "Straße", "[a-z]+", "aAaAa", "𐐨",
    ] {
        let baseline = regex::RegexBuilder::new(&regex::escape(query))
            .case_insensitive(true)
            .build()
            .unwrap();
        let pattern = literal(query).unwrap();
        for pad in 0..32 {
            let text = format!(
                "{}éſKkſKKKs XS Σσς Straße [A-Z]+ 😀 𐐀aaaaaa{query}",
                ".".repeat(pad)
            );
            let expected = baseline.find_iter(&text).map(|m| (m.start(), m.end()));
            let actual = pattern.find_iter(&text).map(|m| (m.start(), m.end()));
            assert!(actual.eq(expected), "{query:?} in {text:?}");
        }
    }
}

#[test]
fn malformed_escapes_and_padding() {
    for uri in [
        "",
        "plain",
        "a+b%20c",
        "%",
        "%FF",
        "%%f0%9F%90%BE",
        "%0¿",
        "a%4%20",
        "É節",
    ] {
        assert_eq!(
            decode_bytes(uri),
            percent_decode_str(uri).collect::<Vec<_>>()
        );
        assert_eq!(decode_uri(uri), percent_decode_str(uri).decode_utf8().ok());
        assert_eq!(
            encode_word(uri),
            utf8_percent_encode(uri, NON_ALPHANUMERIC).to_string()
        );
    }
    for data in [
        "", "AQ", "AQ==", "AQ=\n= ", "AR==", "AQI=", "AQJ=", "A===", "////", "AA==AAA=", "AA-A",
    ] {
        let filtered: Vec<_> = data.bytes().filter(|b| !b.is_ascii_whitespace()).collect();
        assert_eq!(decode_image(data), STANDARD.decode(filtered).ok());
    }
    for len in 0..=256 {
        let bytes = (0..len).map(|n| n as u8).collect::<Vec<_>>();
        let encoded = encode_png(&bytes);
        assert_eq!(encoded, STANDARD.encode(&bytes));
        assert_eq!(decode_image(&encoded), Some(bytes));
    }
}

#[test]
fn every_bundled_member_matches_and_rejects_crc_damage() {
    let book = include_bytes!("../../../assets/the-wind-in-the-willows.epub");
    let mut reference = zip::ZipArchive::new(Cursor::new(book)).unwrap();
    let mut candidate = Archive::new(Cursor::new(book)).unwrap();
    for i in 0..reference.len() {
        let mut entry = reference.by_index(i).unwrap();
        let mut member = candidate.by_name(entry.name()).unwrap();
        let (mut a, mut b) = (Vec::new(), Vec::new());
        entry.read_to_end(&mut a).unwrap();
        member.read_to_end(&mut b).unwrap();
        assert_eq!(member.size(), entry.size());
        assert_eq!(member.crc32(), entry.crc32());
        assert!(a == b, "different contents for {}", entry.name());
    }
    let mut broken = book.to_vec();
    let entry = reference.by_name("mimetype").unwrap();
    broken[entry.data_start().unwrap() as usize] ^= 1;
    let mut archive = Archive::new(Cursor::new(broken)).unwrap();
    let mut entry = archive.by_name("mimetype").unwrap();
    assert!(entry.read_to_end(&mut Vec::new()).is_err());
}
