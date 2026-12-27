//! General library adapter for the original build. The archive reader
//! still uses raw DEFLATE, since ZIP members have no zlib envelope.
pub fn unpack(z: Vec<u8>, size: usize, limit: usize) -> Option<Vec<u8>> {
    if size > limit {
        return None;
    }
    let mut data = vec![0u8; size];
    let written = zip::decompress(&z, &mut data).ok()?;
    if written != size {
        return None;
    }
    Some(data)
}

// str::find owns pattern selection. It needs no precomputed prefix table.
pub fn prefixes(_needle: &[u8]) -> Vec<usize> {
    Vec::new()
}

pub fn next_match(text: &str, needle: &str, _links: &[usize]) -> Option<usize> {
    text.find(needle)
}

// General centered interpolation with replicated borders. Same 3:1 filter
// as Plane::sample, with the horizontal and vertical rates known to be two.
pub fn chroma(near: &[u8], far: &[u8], out: &mut [u8]) {
    for x in 0..out.len() {
        let col = x / 2;
        let adj = if x % 2 == 0 {
            col.saturating_sub(1)
        } else {
            (col + 1).min(near.len() - 1)
        };
        let middle = 9 * near[col] as usize;
        let sides = 3 * (near[adj] as usize + far[col] as usize);
        out[x] = ((middle + sides + far[adj] as usize + 8 - x % 2) >> 4) as u8;
    }
}
