//! Reader-specific paths substituted by rebookreader/general.rs in the
//! standard-library build. Shared parsing and error handling stay in place.
use crate::art::png::adler;
use crate::kernels;
use inflate::inflate;

pub fn unpack(z: Vec<u8>, size: usize, limit: usize) -> Option<Vec<u8>> {
    if z.len() < 8
        || z[0] & 15 != 8
        || z[0] > 120
        || z[1] & 32 != 0
        || (z[0] as usize * 256 + z[1] as usize) % 31 != 0
        || size > limit
    {
        return None;
    }
    let end = z.len() - 4;
    let mut data = vec![0u8; size];
    let (written, read) = inflate(&z[2..end], &mut data).ok()?;
    let expected = u32::from_be_bytes([z[end], z[end + 1], z[end + 2], z[end + 3]]);
    if read != end - 2 || written != size || adler(1, &data) != expected {
        return None;
    }
    Some(data)
}

// KMP prefix lengths keep near-misses linear even in a long repeated passage.
fn advance(needle: &[u8], links: &[usize], mut matched: usize, byte: u8) -> usize {
    while matched > 0 && needle[matched] != byte {
        matched = links[matched - 1];
    }
    if needle[matched] == byte {
        matched + 1
    } else {
        0
    }
}

pub fn prefixes(needle: &[u8]) -> Vec<usize> {
    let mut links = Vec::with_capacity(needle.len());
    links.push(0usize);
    let mut matched = 0usize;
    for i in 1..needle.len() {
        matched = advance(needle, links.as_slice(), matched, needle[i]);
        links.push(matched);
    }
    links
}

pub fn next_match(text: &str, needle: &str, links: &[usize]) -> Option<usize> {
    let text = text.as_bytes();
    let needle = needle.as_bytes();
    let mut i = 0usize;
    let mut matched = 0usize;
    while i < text.len() {
        if matched == 0 {
            i += kernels::find(&text[i..], needle[0]);
            if i == text.len() {
                return None;
            }
            matched = 1;
        } else {
            matched = advance(needle, links, matched, text[i]);
        }
        i += 1;
        if matched == needle.len() {
            return Some(i - matched);
        }
    }
    None
}

// Expand a centered 4:2:0 row to the luma width. Compute eight left/right
// pairs together and interleave them as low/high bytes of one u16. Values
// before the shift never exceed 16*255+8. Replicate both borders and keep
// the same +8 / +7 alternating rounding as the general sampler.
pub fn chroma(near: &[u8], far: &[u8], out: &mut [u8]) {
    use std::simd::{Simd, ToBytes};
    let mut i = 0usize;
    while i < near.len() {
        if i > 0 && i + 8 < near.len() {
            let triple = Simd::<u16, 8>::splat(3);
            let shift = Simd::<u16, 8>::splat(4);
            let center = Simd::<u8, 8>::from_slice(&near[i..]).cast::<u16>() * triple
                + Simd::<u8, 8>::from_slice(&far[i..]).cast::<u16>();
            let left = Simd::<u8, 8>::from_slice(&near[i - 1..]).cast::<u16>() * triple
                + Simd::<u8, 8>::from_slice(&far[i - 1..]).cast::<u16>();
            let right = Simd::<u8, 8>::from_slice(&near[i + 1..]).cast::<u16>() * triple
                + Simd::<u8, 8>::from_slice(&far[i + 1..]).cast::<u16>();
            let even = (center * triple + left + Simd::splat(8)) >> shift;
            let odd = (center * triple + right + Simd::splat(7)) >> shift;
            let pairs = even | (odd << Simd::splat(8));
            pairs.to_le_bytes().copy_to_slice(&mut out[2 * i..]);
            i += 8;
        } else {
            let left = i.saturating_sub(1);
            let right = (i + 1).min(near.len() - 1);
            let center = 3 * (3 * near[i] as usize + far[i] as usize);
            let a = 3 * near[left] as usize + far[left] as usize;
            let b = 3 * near[right] as usize + far[right] as usize;
            out[2 * i] = ((center + a + 8) >> 4) as u8;
            if 2 * i + 1 < out.len() {
                out[2 * i + 1] = ((center + b + 7) >> 4) as u8;
            }
            i += 1;
        }
    }
}
