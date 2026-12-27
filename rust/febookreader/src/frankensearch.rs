//! Lossless literal-search candidates using FrankenSearch's in-memory index.
//! A block containing the query must contain all of its characters and adjacent
//! pairs. The converse is false, so the ordinary matcher still checks offsets.
use crate::book::{Book, Chapter};
use frankensearch_index::InMemoryVectorIndex;

// Keep the raw f32 vectors below 1.2 MiB even for books with short paragraphs.
// Adjacent blocks can share a row, but the final match never crosses blocks.
const MAX_ROWS: usize = 768;
const CHARS: usize = 128;
const PAIRS: usize = 16 * 16;
const DIM: usize = CHARS + PAIRS + 1;

fn mark(text: &str, vector: &mut [f32], value: f32) {
    let mut previous = None;
    for c in text.chars() {
        // Long s and Kelvin sign are the only non-ASCII members of ASCII
        // simple fold classes. Other non-ASCII characters share one bucket.
        let key = match c {
            'ſ' => b's',
            'K' => b'k',
            c if c.is_ascii() => c.to_ascii_lowercase() as u8,
            _ => 127,
        };
        vector[usize::from(key)] = value;
        // Pair classes only rule groups out. Folding two letters into the
        // same class can add work to the verifier but cannot drop a match.
        let class = match key {
            b'a'..=b'm' => key - b'a',
            b'n'..=b'z' => key - b'n',
            b'0'..=b'9' => 13,
            b' ' | b'\t' | b'\n' | b'\r' => 14,
            _ => 15,
        };
        let current = usize::from(class);
        if let Some(last) = previous {
            vector[CHARS + last * 16 + current] = value;
        }
        previous = Some(current);
    }
}

fn normalize(row: &mut [f32]) {
    let length = row.iter().map(|x| x * x).sum::<f32>().sqrt();
    for x in row {
        *x /= length;
    }
}

pub struct Index {
    vectors: InMemoryVectorIndex,
    starts: Vec<usize>,
    group: usize,
}

impl Index {
    fn build(chapters: &[Chapter]) -> Option<Self> {
        let mut starts = Vec::with_capacity(chapters.len());
        let mut total = 0;
        for chapter in chapters {
            starts.push(total);
            total += chapter.blocks.len();
        }
        if total == 0 {
            return None;
        }
        let group = total.div_ceil(MAX_ROWS);
        let rows = total.div_ceil(group);
        let mut data = Vec::with_capacity(rows);
        for (i, block) in chapters.iter().flat_map(|ch| &ch.blocks).enumerate() {
            if i % group == 0 {
                data.push(vec![-1.0; DIM]);
            }
            mark(&block.text, &mut data[i / group], 0.0);
        }
        // The last component stays negative, so even a row with every feature
        // present has a finite norm. The query never requests this component.
        for row in &mut data {
            normalize(row);
        }
        let ids = (0..rows).map(|i| i.to_string()).collect();
        let vectors = InMemoryVectorIndex::from_vectors(ids, data, DIM).ok()?;
        Some(Self {
            vectors,
            starts,
            group,
        })
    }

    fn search(&self, query: &str) -> Option<Vec<bool>> {
        if query.is_empty() {
            return None;
        }
        let mut request = [0.0; DIM];
        mark(query, &mut request, 1.0);
        normalize(&mut request);
        // A score of zero means no required feature was missing. Every missing
        // feature contributes a strictly negative term. No cancellation, epsilon
        // or approximate ranking is involved, including after f16 conversion.
        let count = self.vectors.record_count();
        let limit = count.min(32);
        let mut hits = self.vectors.search_top_k(&request, limit, None).ok()?;
        // If the boundary ties, fetch the entire tie set. Never use the UI's
        // 500-match cap as a candidate limit: results are in book order.
        if count > limit && hits.last()?.score == 0.0 {
            hits = self.vectors.search_top_k(&request, count, None).ok()?;
        }
        let mut keep = vec![false; count];
        for hit in hits {
            if hit.score == 0.0 {
                *keep.get_mut(hit.index as usize)? = true;
            }
        }
        Some(keep)
    }
}

#[derive(Default)]
pub struct Candidates<'a> {
    index: Option<&'a Index>,
    keep: Vec<bool>,
}

impl Candidates<'_> {
    pub fn includes(&self, chapter: usize, block: usize) -> bool {
        let Some(index) = self.index else { return true };
        self.keep[(index.starts[chapter] + block) / index.group]
    }
}

impl Book {
    pub fn candidates(&self, query: &str) -> Candidates<'_> {
        // A Book is immutable after parsing. Opening a different book creates
        // a new cell. If the index is unavailable, scan the original text.
        if let Some(index) = self
            .search_index
            .get_or_init(|| Index::build(&self.chapters))
            && let Some(keep) = index.search(query)
        {
            Candidates {
                index: Some(index),
                keep,
            }
        } else {
            // The comparison harness must never credit a fallback scan to
            // FrankenSearch. Normal interactive readers remain usable on error.
            if !query.is_empty() && std::env::var("LEAFLINE_REQUIRE_INDEX").as_deref() == Ok("1") {
                panic!("FrankenSearch index unavailable for a nonempty query");
            }
            Candidates::default()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::backend::literal;

    #[test]
    fn prunes_reuses_and_preserves_unicode_and_tied_hits() {
        let mut file = tempfile::Builder::new().suffix(".txt").tempfile().unwrap();
        use std::io::Write;
        writeln!(file, "Kit ſong, Καφές 風. [x] [x]\n").unwrap();
        for i in 0..540 {
            writeln!(file, "Plate {i} in the hall.\n").unwrap();
        }
        writeln!(file, "Another KIT and a song.").unwrap();
        let book = Book::open(file.path().to_str().unwrap()).unwrap();
        let first = book.candidates("kit");
        assert!(first.includes(0, 0));
        assert!(!first.includes(0, 1));
        assert!(first.includes(0, 541));
        for query in ["KIT", "ſong", "Σ", "風", "[x]", "plate", "hall", "a", "zz"] {
            let candidates = book.candidates(query);
            assert!(std::ptr::eq(
                first.index.unwrap(),
                candidates.index.unwrap()
            ));
            let literal = literal(query).unwrap();
            for (i, block) in book.chapters[0].blocks.iter().enumerate() {
                if literal.is_match(&block.text) {
                    assert!(candidates.includes(0, i), "lost {query:?} in {i}");
                }
            }
        }
    }
}
