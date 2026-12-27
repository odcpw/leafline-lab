//! 8-bit Huffman JPEG (SOF0, SOF2). Coefficients stay quantized between
//! scans; interleaved scans visit the MCU padding, individual scans do not.
//! Input and RGBA are each capped at 64 MiB, the padded coefficient grid at
//! 100 MiB. The scan budget counts band positions plus a fixed block charge.
//! No EXIF orientation or ICC color management is applied.

type Checked<T> = Result<T, &'static str>;

// Spectral position -> row-major DCT position.
static ZIG: [usize; 64] = [
    0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5,
    12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
];

fn word(data: &[u8], i: usize) -> usize {
    (data[i] as usize) * 256 + data[i + 1] as usize
}

fn marker(data: &[u8], pos: &mut usize) -> Checked<u8> {
    if *pos >= data.len() || data[*pos] != 255 {
        return Err("Missing JPEG marker");
    }
    while *pos < data.len() && data[*pos] == 255 {
        *pos += 1;
    }
    if *pos == data.len() || data[*pos] == 0 {
        return Err("Invalid JPEG marker");
    }
    let tag = data[*pos];
    *pos += 1;
    Ok(tag)
}

fn segment<'a>(data: &'a [u8], pos: &mut usize) -> Checked<&'a [u8]> {
    let start = *pos;
    if start + 2 > data.len() {
        return Err("Missing JPEG segment length");
    }
    let size = word(data, start);
    if size < 2 || start + size > data.len() {
        return Err("Invalid JPEG segment length");
    }
    *pos = start + size;
    Ok(&data[start + 2..start + size])
}

#[derive(Clone, Copy)]
struct Huffman {
    counts: [usize; 16],
    symbols: [u8; 256],
    // Entries pack bit length and symbol. Zero means a long or invalid code.
    short: [u16; 256],
    short_end: usize,
    short_count: usize,
    defined: bool,
}

impl Huffman {
    fn index_short_codes(&mut self) {
        // Canonical codes fill a contiguous prefix of the 8-bit space.
        // The DHT free-space check leaves at least the all-ones entry free.
        let mut end = 0usize;
        let mut index = 0usize;
        for len in 1..9 {
            let copies = 256usize >> len;
            for _ in 0..self.counts[len - 1] {
                let entry = ((len as u16) << 8) | self.symbols[index] as u16;
                for j in end..end + copies {
                    self.short[j] = entry;
                }
                end += copies;
                index += 1;
            }
        }
        for j in end..256 {
            self.short[j] = 0;
        }
        self.short_end = end;
        self.short_count = index;
    }
}

struct Tables {
    quant: [[u8; 64]; 4],
    huff: [Huffman; 8], // DC 0..4, AC 4..8
    restart: usize,
}

impl Tables {
    fn new() -> Tables {
        let empty = Huffman {
            counts: [0; 16], symbols: [0; 256], short: [0; 256],
            short_end: 0, short_count: 0, defined: false,
        };
        Tables { quant: [[0; 64]; 4], huff: [empty; 8], restart: 0 }
    }

    fn dqt(&mut self, data: &[u8]) -> Checked<()> {
        let mut i = 0;
        if data.is_empty() || data.len() % 65 != 0 {
            return Err("Expected 8-bit JPEG quantization tables");
        }
        while i < data.len() {
            let slot = data[i] as usize;
            if slot > 3 {
                return Err("Unsupported JPEG quantization table");
            }
            for k in 0..64 {
                let q = data[i + k + 1];
                if q == 0 {
                    return Err("Zero JPEG quantizer");
                }
                self.quant[slot][ZIG[k]] = q;
            }
            i += 65;
        }
        Ok(())
    }

    fn dht(&mut self, data: &[u8]) -> Checked<()> {
        // Validate every definition, but expand each slot just once per segment.
        let mut changed = [false; 8];
        let mut i = 0;
        if data.is_empty() {
            return Err("Empty JPEG Huffman segment");
        }
        while i < data.len() {
            let spec = data[i];
            if i + 17 > data.len() || spec & 0xec != 0 {
                return Err("Invalid JPEG Huffman table header");
            }
            let ac = spec >= 16;
            let slot = (spec & 3) as usize + if ac { 4 } else { 0 };
            let table = &mut self.huff[slot];
            i += 1;
            let mut free = 1usize;
            let mut total = 0usize;
            for n in 0..16 {
                let count = data[i + n] as usize;
                // An all-ones code is reserved so padding cannot be data.
                if count >= 2 * free {
                    return Err("Oversubscribed JPEG Huffman table");
                }
                free = 2 * free - count;
                total += count;
                table.counts[n] = count;
            }
            i += 16;
            if total == 0 || total > 256 || i + total > data.len() {
                return Err("Invalid JPEG Huffman symbol count");
            }
            for n in 0..total {
                let s = data[i + n];
                if (ac && (s & 15) > 10) || (!ac && s > 11) {
                    return Err("Invalid 8-bit JPEG Huffman symbol");
                }
                table.symbols[n] = s;
            }
            table.defined = true;
            changed[slot] = true;
            i += total;
        }
        for slot in 0..8 {
            if changed[slot] {
                self.huff[slot].index_short_codes();
            }
        }
        Ok(())
    }
}

struct Plane {
    id: u8,
    h: usize,
    v: usize,
    sx: usize,
    sy: usize,
    width: usize,
    height: usize,
    stride: usize, // padded blocks across
    qslot: usize,
    quant: [u8; 64],
    // Lowest transmitted bit of each spectral position, or 255 if absent.
    bits: [u8; 64],
    coeff: Vec<i16>,
    pixels: Vec<u8>,
}

#[derive(Default)]
struct Frame {
    width: usize,
    height: usize,
    cols: usize, // MCUs across
    rows: usize,
    progressive: bool,
    planes: Vec<Plane>,
}

fn ceil(n: usize, d: usize) -> usize {
    (n + d - 1) / d
}

fn frame(data: &[u8], progressive: bool) -> Checked<Frame> {
    if data.len() < 6 || data[0] != 8 {
        return Err("Expected 8-bit JPEG frame");
    }
    let height = word(data, 1);
    let width = word(data, 3);
    let n = data[5] as usize;
    if width == 0 || height == 0 || width > 8192 || height > 8192 || width * height > 16 * 1024 * 1024 {
        return Err("Invalid or oversized JPEG dimensions");
    }
    if (n != 1 && n != 3) || data.len() != 6 + 3 * n {
        return Err("Expected grayscale or three-component JPEG");
    }
    let mut max_h = 0usize;
    let mut max_v = 0usize;
    let mut blocks = 0usize;
    for c in 0..n {
        let i = 6 + 3 * c;
        let h = (data[i + 1] >> 4) as usize;
        let v = (data[i + 1] & 15) as usize;
        if h == 0 || h > 4 || v == 0 || v > 4 || data[i + 2] > 3 {
            return Err("Invalid JPEG component parameters");
        }
        max_h = max_h.max(h);
        max_v = max_v.max(v);
        blocks += h * v;
    }
    if blocks > 10 {
        return Err("Unsupported JPEG MCU size");
    }
    let cols = ceil(width, 8 * max_h);
    let rows = ceil(height, 8 * max_v);
    // Includes edge padding. At most 100 MiB of 16-bit coefficient storage.
    if cols * rows * blocks > 819200 {
        return Err("Oversized JPEG block grid");
    }
    let mut planes = Vec::new();
    for c in 0..n {
        let i = 6 + 3 * c;
        let id = data[i];
        for j in 0..c {
            if data[6 + 3 * j] == id {
                return Err("Duplicate JPEG component");
            }
        }
        let h = (data[i + 1] >> 4) as usize;
        let v = (data[i + 1] & 15) as usize;
        if max_h % h != 0 || max_v % v != 0 {
            return Err("Fractional JPEG sampling is unsupported");
        }
        let sx = max_h / h;
        let sy = max_v / v;
        planes.push(Plane {
            id, h, v, sx, sy, width: ceil(width, sx), height: ceil(height, sy),
            stride: cols * h, qslot: data[i + 2] as usize,
            quant: [0; 64], bits: [255; 64], coeff: Vec::new(), pixels: Vec::new(),
        });
    }
    Ok(Frame { width, height, cols, rows, planes, progressive })
}

struct Part {
    plane: usize,
    dc: usize,
    ac: usize,
}

struct Scan {
    parts: Vec<Part>,
    first: usize,
    last: usize,
    high: u8,
    low: u8,
    progressive: bool,
}

fn scan_header(f: &mut Frame, t: &Tables, data: &[u8]) -> Checked<Scan> {
    if data.is_empty() {
        return Err("Empty JPEG scan header");
    }
    let n = data[0] as usize;
    if n == 0 || n > f.planes.len() || data.len() != 4 + 2 * n {
        return Err("Invalid JPEG scan component count");
    }
    let first = data[1 + 2 * n] as usize;
    let last = data[2 + 2 * n] as usize;
    let high = data[3 + 2 * n] >> 4;
    let low = data[3 + 2 * n] & 15;
    if f.progressive {
        if first > last || last > 63 || (first == 0 && last != 0) || (first != 0 && n != 1)
            || low > 13 || high > 13 || (high != 0 && high != low + 1) {
            return Err("Invalid progressive JPEG scan parameters");
        }
    } else if first != 0 || last != 63 || high != 0 || low != 0 {
        return Err("Invalid baseline JPEG scan parameters");
    }
    let mut parts = Vec::new();
    for j in 0..n {
        let id = data[1 + 2 * j];
        let selectors = data[2 + 2 * j];
        let dc = (selectors >> 4) as usize;
        let ac = (selectors & 15) as usize;
        let mut plane = 0;
        while plane < f.planes.len() && f.planes[plane].id != id {
            plane += 1;
        }
        if plane == f.planes.len() || dc > 3 || ac > 3 {
            return Err("Invalid JPEG scan selector");
        }
        if first == 0 && high == 0 && !t.huff[dc].defined {
            return Err("Missing JPEG DC table");
        }
        if last != 0 && !t.huff[4 + ac].defined {
            return Err("Missing JPEG AC table");
        }
        let p = &mut f.planes[plane];
        if first > 0 && p.bits[0] == 255 {
            return Err("JPEG AC scan before DC");
        }
        // This also rules out duplicate components within a scan.
        let expected = if high == 0 { 255 } else { high };
        for k in first..last + 1 {
            if p.bits[k] != expected {
                return Err("Overlapping or out-of-order JPEG scans");
            }
            p.bits[k] = low;
        }
        if first == 0 && high == 0 {
            // Table numbers may be reassigned between components.
            p.quant = t.quant[p.qslot];
            if p.quant[0] == 0 {
                return Err("Missing JPEG quantization table");
            }
        }
        parts.push(Part { plane, dc, ac: 4 + ac });
    }
    Ok(Scan { parts, first, last, high, low, progressive: f.progressive })
}

// One entropy-coded segment at a time. No lookahead through markers.
struct Entropy<'a> {
    bytes: &'a [u8],
    pos: usize,
    pending: u32,
    left: usize,
    predictor: [i32; 3],
    eob: usize,
}

impl<'a> Entropy<'a> {
    // n <= 14; at most seven bits left over after a call.
    fn take(&mut self, n: usize) -> Checked<u32> {
        while self.left < n {
            if self.pos == self.bytes.len() {
                return Err("Truncated JPEG entropy data");
            }
            let b = self.bytes[self.pos];
            self.pos += 1;
            if b == 255 {
                if self.pos == self.bytes.len() || self.bytes[self.pos] != 0 {
                    return Err("Early marker in JPEG entropy data");
                }
                self.pos += 1;
            }
            self.pending = (self.pending << 8) | b as u32;
            self.left += 8;
        }
        self.left -= n;
        let value = self.pending >> self.left;
        self.pending &= (1u32 << self.left) - 1;
        Ok(value)
    }

    fn symbol(&mut self, table: &Huffman) -> Checked<u8> {
        // Peek, never prefetch: even a whole unused byte of ones must not
        // become permissible padding. Leave FF stuffing and markers to take.
        if self.pos < self.bytes.len() {
            let next = self.bytes[self.pos];
            if next != 255 {
                let bits = (self.pending << 8) | next as u32;
                let prefix = (bits >> self.left) as usize;
                let entry = table.short[prefix];
                if entry != 0 {
                    let n = (entry >> 8) as usize;
                    if n > self.left {
                        self.pos += 1;
                        self.left += 8;
                        self.pending = bits;
                    }
                    self.left -= n;
                    self.pending &= (1u32 << self.left) - 1;
                    return Ok(entry as u8);
                }
                // No code of length <= 8 matched. Resume the canonical
                // walk at bit nine, keeping exactly the unconsumed suffix.
                self.pos += 1;
                self.pending = bits & ((1u32 << self.left) - 1);
                return self.walk(table, 8, prefix - table.short_end, table.short_count);
            }
        }
        self.walk(table, 0, 0, 0)
    }

    fn walk(
        &mut self, table: &Huffman, start: usize, mut rank: usize, mut base: usize,
    ) -> Checked<u8> {
        for i in start..16 {
            rank = rank * 2 + self.take(1)? as usize;
            let count = table.counts[i];
            if rank < count {
                return Ok(table.symbols[base + rank]);
            }
            rank -= count;
            base += count;
        }
        Err("Unknown JPEG Huffman code")
    }

    fn signed(&mut self, n: usize) -> Checked<i32> {
        if n == 0 {
            return Ok(0);
        }
        let value = self.take(n)? as i32;
        if value < (1i32 << (n - 1)) {
            Ok(value + 1 - (1i32 << n))
        } else {
            Ok(value)
        }
    }

    fn finish_segment(&mut self) -> Checked<()> {
        if self.eob != 0 || self.pending != (1u32 << self.left) - 1 {
            return Err("Invalid JPEG end-of-band run or padding");
        }
        self.predictor = [0; 3];
        self.pending = 0;
        self.left = 0;
        Ok(())
    }

    fn correct(&mut self, coeff: &mut i16, low: u8) -> Checked<()> {
        // Unlike DC's two's-complement refinement, AC adds a magnitude bit.
        if self.take(1)? != 0 {
            let delta = 1i16 << low;
            if *coeff < 0 {
                *coeff -= delta;
            } else {
                *coeff += delta;
            }
        }
        Ok(())
    }

    fn ac(&mut self, block: &mut [i16], scan: &Scan, table: &Huffman) -> Checked<()> {
        let mut k = scan.first.max(1);
        let refine = scan.high != 0;
        while k <= scan.last && self.eob == 0 {
            let s = self.symbol(table)?;
            let run = (s >> 4) as usize;
            let size = (s & 15) as usize;
            if size == 0 && run < 15 {
                if !scan.progressive && run != 0 {
                    return Err("Invalid baseline JPEG end-of-block code");
                }
                self.eob = (1usize << run) + self.take(run)? as usize;
                break;
            }
            if refine && size > 1 {
                return Err("Invalid JPEG AC refinement size");
            }
            // A zero-size symbol here is ZRL: consume the 16th zero too.
            let value = self.signed(size)? * (1i32 << scan.low);
            if value < -2047 || value > 2047 {
                return Err("JPEG AC coefficient out of range");
            }
            // scan_header rules out overlap: an initial band is all zero.
            // Jump over the run directly (including ZRL's 16th position).
            if !refine {
                k += run;
                if k > scan.last {
                    return Err("JPEG zero run exceeds band");
                }
                block[ZIG[k]] = value as i16;
                k += 1;
                continue;
            }
            let mut zeros = run + 1;
            while zeros != 0 {
                if k > scan.last {
                    return Err("JPEG zero run exceeds band");
                }
                let i = ZIG[k];
                if block[i] != 0 {
                    self.correct(&mut block[i], scan.low)?;
                } else {
                    zeros -= 1;
                    if zeros == 0 {
                        block[i] = value as i16;
                    }
                }
                k += 1;
            }
        }
        if self.eob > 0 {
            // EOB runs skip new values, but not existing coefficients' bits.
            if refine {
                while k <= scan.last {
                    let i = ZIG[k];
                    if block[i] != 0 {
                        self.correct(&mut block[i], scan.low)?;
                    }
                    k += 1;
                }
            }
            self.eob -= 1;
        }
        Ok(())
    }

    fn block(&mut self, block: &mut [i16], scan: &Scan, part: &Part, t: &Tables) -> Checked<()> {
        if scan.first == 0 {
            if scan.high == 0 {
                let size = self.symbol(&t.huff[part.dc])?;
                let dc = self.predictor[part.plane] + self.signed(size as usize)?;
                let value = dc * (1i32 << scan.low);
                if value < -2048 || value > 2047 {
                    return Err("JPEG DC coefficient out of range");
                }
                self.predictor[part.plane] = dc;
                block[0] = value as i16;
            } else {
                let value = block[0] | ((self.take(1)? as i16) << scan.low);
                if value > 2047 {
                    return Err("JPEG DC refinement out of range");
                }
                block[0] = value;
            }
        }
        if scan.last != 0 {
            self.ac(block, scan, &t.huff[part.ac])?;
        }
        Ok(())
    }
}

fn read_scan(
    f: &mut Frame,
    t: &Tables,
    scan: &Scan,
    bytes: &[u8],
    start: usize,
    budget: &mut usize,
) -> Checked<usize> {
    let interleaved = scan.parts.len() > 1;
    let first = &f.planes[scan.parts[0].plane];
    let cols = if interleaved { f.cols } else { ceil(first.width, 8) };
    let rows = if interleaved { f.rows } else { ceil(first.height, 8) };
    let mut units = 0usize;
    for part in &scan.parts {
        let p = &f.planes[part.plane];
        units += if interleaved { p.h * p.v } else { 1 };
    }
    // Bound full-band sweeps even for very short entropy streams (EOB runs).
    let blocks = cols * rows * units;
    let work = blocks * (8 + scan.last + 1 - scan.first);
    if work > *budget {
        return Err("JPEG scan work limit exceeded");
    }
    *budget -= work;
    if scan.first == 0 && scan.high == 0 {
        if blocks > (bytes.len() - start) * 8 {
            return Err("Truncated JPEG DC scan");
        }
        for part in &scan.parts {
            let p = &mut f.planes[part.plane];
            let count = p.stride * f.rows * p.v * 64;
            if p.coeff.try_reserve_exact(count).is_err() {
                return Err("Cannot allocate JPEG coefficients");
            }
            p.coeff.resize(count, 0);
        }
    }
    let mut entropy = Entropy { bytes, pos: start, pending: 0, left: 0, predictor: [0; 3], eob: 0 };
    let mut rst = 0u8;
    let mut remaining = t.restart;
    for my in 0..rows {
        for mx in 0..cols {
            if t.restart != 0 {
                if remaining == 0 {
                    entropy.finish_segment()?;
                    if marker(bytes, &mut entropy.pos)? != 0xd0 + rst {
                        return Err("Invalid JPEG restart sequence");
                    }
                    rst = (rst + 1) % 8;
                    remaining = t.restart;
                }
                remaining -= 1;
            }
            for part in &scan.parts {
                let p = &mut f.planes[part.plane];
                let nx = if interleaved { p.h } else { 1 };
                let ny = if interleaved { p.v } else { 1 };
                for v in 0..ny {
                    let row = (my * ny + v) * p.stride + mx * nx;
                    for h in 0..nx {
                        let i = (row + h) * 64;
                        entropy.block(&mut p.coeff[i..i + 64], scan, part, t)?;
                    }
                }
            }
        }
    }
    entropy.finish_segment()?;
    Ok(entropy.pos)
}

// Separable 8-point Q13 IDCT. Factor the *integer* weights exactly:
// e.g. 4433 + 6270 = 10703, but 4433 - 15137 = -10704. Do not
// round any shared product. Only the two original pass shifts round.
#[inline(always)]
fn inverse(x: [i64; 8], shift: usize) -> [i64; 8] {
    let bias = 1i64 << (shift - 1);
    let a = ((x[0] + x[4]) << 13) + bias;
    let b = ((x[0] - x[4]) << 13) + bias;
    let even = 4433 * (x[2] + x[6]);
    let c = even + 6270 * x[2];
    let d = even - 15137 * x[6];
    let p = x[1] + x[5];
    let q = x[3] + x[7];
    let common = 9633 * (p + q);
    let u = common - 3196 * p;
    let v = common - 16069 * q;
    let r = 7373 * (x[1] + x[7]);
    let s = 20995 * (x[3] + x[5]);
    let e = u - r + 12299 * x[1];
    let f = v - s + 25172 * x[3];
    let g = u - s + 16819 * x[5];
    let h = v - r + 2446 * x[7];
    [
        (a + c + e) >> shift, (b + d + f) >> shift,
        (b - d + g) >> shift, (a - c + h) >> shift,
        (a - c - h) >> shift, (b - d - g) >> shift,
        (b + d - f) >> shift, (a + c - e) >> shift,
    ]
}

fn byte(value: i32) -> u8 {
    value.min(255).max(0) as u8
}

// Each first-pass result stays in one column. Test quantized ACs before
// loading their quantizers: all quantizers in a decoded plane are nonzero.
fn write_block(coeff: &[i16], quant: &[u8; 64], pixels: &mut [u8], pitch: usize, lines: usize) {
    let mut columns = [[0i64; 8]; 8];
    let mut horizontal = false;
    let mut vertical = false;
    for x in 0..8 {
        let ac = coeff[x + 8] | coeff[x + 16] | coeff[x + 24] | coeff[x + 32]
            | coeff[x + 40] | coeff[x + 48] | coeff[x + 56];
        if ac == 0 {
            if coeff[x] == 0 {
                continue;
            }
            // With no vertical AC, (8192 * dc + 1024) >> 11 = 4 * dc.
            let value = coeff[x] as i64 * quant[x] as i64 * 4;
            columns[x] = [value; 8];
        } else {
            vertical = true;
            let mut column = [0i64; 8];
            for y in 0..8 {
                let k = y * 8 + x;
                column[y] = coeff[k] as i64 * quant[k] as i64;
            }
            columns[x] = inverse(column, 11);
        }
        if x != 0 {
            horizontal = true;
        }
    }
    let mut row = [0u8; 8];
    for y in 0..lines {
        // A block with no vertical AC repeats the first row. If there is
        // no horizontal AC either, this reduces to one rounded DC sample.
        if y == 0 || vertical {
            if horizontal {
                let values = inverse([
                    columns[0][y], columns[1][y], columns[2][y], columns[3][y],
                    columns[4][y], columns[5][y], columns[6][y], columns[7][y],
                ], 18);
                for x in 0..8 {
                    row[x] = byte(128 + values[x] as i32);
                }
            } else {
                let value = byte(128 + ((columns[0][y] + 16) >> 5) as i32);
                row = [value; 8];
            }
        }
        let start = y * pitch;
        pixels[start..start + 8].copy_from_slice(&row);
    }
}

impl Plane {
    fn reconstruct(&mut self) -> Checked<()> {
        let pitch = self.stride * 8;
        let len = pitch * self.height;
        if self.pixels.try_reserve_exact(len).is_err() {
            return Err("Cannot allocate JPEG plane");
        }
        self.pixels.resize(len, 0);
        let cols = ceil(self.width, 8);
        for by in 0..ceil(self.height, 8) {
            let lines = (self.height - 8 * by).min(8);
            for bx in 0..cols {
                let start = (by * self.stride + bx) * 64;
                let dest = by * 8 * pitch + bx * 8;
                write_block(
                    &self.coeff[start..start + 64], &self.quant,
                    &mut self.pixels[dest..], pitch, lines,
                );
            }
        }
        // Release each plane's quantized blocks before allocating the next
        // pixel plane; no coefficient buffers coexist with the RGBA output.
        self.coeff = Vec::new();
        Ok(())
    }

    fn sample(&self, x: usize, y: usize) -> i32 {
        let pitch = self.stride * 8;
        let col = x / self.sx;
        let row = y / self.sy;
        let center = self.pixels[row * pitch + col] as i32;
        if self.sx == 1 && self.sy == 1 {
            return center;
        }
        // Centered 2:1 chroma: interpolate 3:1 toward the nearest adjacent
        // sample, with replicated edges and alternating tie directions.
        if self.sx > 2 || self.sy > 2 || (self.sx == 2 && self.width <= 2) {
            return center;
        }
        let adj_x = if x % 2 == 0 { col.saturating_sub(1) } else { (col + 1).min(self.width - 1) };
        let adj_y = if y % 2 == 0 { row.saturating_sub(1) } else { (row + 1).min(self.height - 1) };
        if self.sy == 1 {
            let near = self.pixels[row * pitch + adj_x] as i32;
            return (3 * center + near + 1 + (x % 2) as i32) >> 2;
        }
        let near = self.pixels[adj_y * pitch + col] as i32;
        if self.sx == 1 {
            return (3 * center + near + 1 + (y % 2) as i32) >> 2;
        }
        let side = self.pixels[row * pitch + adj_x] as i32;
        let corner = self.pixels[adj_y * pitch + adj_x] as i32;
        (9 * center + 3 * (near + side) + corner + 8 - (x % 2) as i32) >> 4
    }
}

// Decode a centered 4:2:0 chroma row. Each pair of luma rows shares the
// same central chroma row, but interpolates vertically in opposite directions.
fn expand_chroma(plane: &Plane, y: usize, dest: &mut [u8]) {
    let row = y / 2;
    let adj = if y % 2 == 0 {
        row.saturating_sub(1)
    } else {
        (row + 1).min(plane.height - 1)
    };
    let pitch = plane.stride * 8;
    let near = row * pitch;
    let far = adj * pitch;
    crate::backend::chroma(
        &plane.pixels[near..near + plane.width],
        &plane.pixels[far..far + plane.width],
        dest,
    );
}

fn render(f: &mut Frame, jfif: bool, adobe: u8) -> Checked<Vec<u8>> {
    if f.planes.is_empty() {
        return Err("Missing JPEG frame");
    }
    for p in &f.planes {
        if p.bits[0] == 255 {
            return Err("Incomplete JPEG component data");
        }
    }
    for p in &mut f.planes {
        p.reconstruct()?;
    }
    let planes = &f.planes;
    let gray = planes.len() == 1;
    let rgb = !gray && !jfif && (adobe == 0 || (adobe == 255
        && planes[0].id == b'R' && planes[1].id == b'G' && planes[2].id == b'B'));
    let mut rgba = Vec::new();
    if rgba.try_reserve_exact(4 * f.width * f.height).is_err() {
        return Err("Cannot allocate JPEG output");
    }
    // Feed both 4:4:4 and 4:2:0 into the same fixed-point conversion.
    // Keep the general sampler for true RGB, grayscale, narrow and other
    // subsampling factors. MCU padding is never part of the active row.
    let yuv = !gray && !rgb && planes.len() == 3;
    let full = yuv && planes.iter().all(|p| {
        p.sx == 1 && p.sy == 1 && p.width == f.width && p.height == f.height
    });
    let half_size = yuv && planes[0].sx == 1 && planes[0].sy == 1
        && planes[0].width == f.width && planes[0].height == f.height
        && planes[1..].iter().all(|p| {
            p.sx == 2 && p.sy == 2 && p.width > 2
                && p.width == (f.width + 1) / 2 && p.height == (f.height + 1) / 2
        });
    if full || half_size {
        let width = f.width;
        let n = if half_size { width } else { 0 };
        let mut ubuf = vec![0u8; n];
        let mut vbuf = vec![0u8; n];
        rgba.resize(4 * width * f.height, 0);
        for row in 0..f.height {
            let dest = &mut rgba[4 * row * width..4 * (row + 1) * width];
            let l = row * planes[0].stride * 8;
            let ys = &planes[0].pixels[l..l + width];
            let (us, vs) = if half_size {
                expand_chroma(&planes[1], row, &mut ubuf);
                expand_chroma(&planes[2], row, &mut vbuf);
                (ubuf.as_slice(), vbuf.as_slice())
            } else {
                let u = row * planes[1].stride * 8;
                let v = row * planes[2].stride * 8;
                (&planes[1].pixels[u..u + width], &planes[2].pixels[v..v + width])
            };
            let mut x = 0usize;
            use std::simd::{Simd, ToBytes};
            use std::simd::cmp::SimdOrd;
            // 8 pixels, i32 lanes. Worst intermediates are under 16 million.
            // Match the scalar Q16 rounding including negative shifts and ties.
            let level = Simd::<i32, 8>::splat(128);
            let half = Simd::<i32, 8>::splat(32768);
            let zero = Simd::<i32, 8>::splat(0);
            let peak = Simd::<i32, 8>::splat(255);
            let shift = Simd::<i32, 8>::splat(16);
            while x + 8 <= width {
                let y = Simd::<u8, 8>::from_slice(&ys[x..]).cast::<i32>();
                let cb = Simd::<u8, 8>::from_slice(&us[x..]).cast::<i32>() - level;
                let cr = Simd::<u8, 8>::from_slice(&vs[x..]).cast::<i32>() - level;
                let r = (y + ((cr * Simd::splat(91881) + half) >> shift)).simd_clamp(zero, peak);
                let g = (y + ((half - cb * Simd::splat(22554) - cr * Simd::splat(46802)) >> shift)).simd_clamp(zero, peak);
                let b = (y + ((cb * Simd::splat(116130) + half) >> shift)).simd_clamp(zero, peak);
                let words = r | (g << Simd::splat(8)) | (b << shift) | Simd::splat(-16777216);
                words.to_le_bytes().copy_to_slice(&mut dest[4 * x..]);
                x += 8;
            }
            while x < width {
                let y = ys[x] as i32;
                let cb = us[x] as i32 - 128;
                let cr = vs[x] as i32 - 128;
                let red = byte(y + ((91881 * cr + 32768) >> 16));
                let green = byte(y + ((-22554 * cb - 46802 * cr + 32768) >> 16));
                let blue = byte(y + ((116130 * cb + 32768) >> 16));
                dest[4 * x..4 * x + 4].copy_from_slice(&[red, green, blue, 255]);
                x += 1;
            }
        }
        return Ok(rgba);
    }
    for y in 0..f.height {
        for x in 0..f.width {
            let a = planes[0].sample(x, y);
            if gray {
                rgba.push(a as u8);
                rgba.push(a as u8);
                rgba.push(a as u8);
            } else {
                let b = planes[1].sample(x, y);
                let c = planes[2].sample(x, y);
                if rgb {
                    rgba.push(a as u8);
                    rgba.push(b as u8);
                    rgba.push(c as u8);
                } else {
                    let cb = b - 128;
                    let cr = c - 128;
                    rgba.push(byte(a + ((91881 * cr + 32768) >> 16)));
                    rgba.push(byte(a + ((-22554 * cb - 46802 * cr + 32768) >> 16)));
                    rgba.push(byte(a + ((116130 * cb + 32768) >> 16)));
                }
            }
            rgba.push(255);
        }
    }
    Ok(rgba)
}

fn image(bytes: &[u8]) -> Checked<(usize, usize, Vec<u8>)> {
    if bytes.len() > 64 * 1024 * 1024 || !bytes.starts_with(&[0xff, 0xd8]) {
        return Err("Invalid or oversized JPEG input");
    }
    let mut tables = Tables::new();
    let mut f = Frame::default();
    let mut pos = 2usize;
    let mut jfif = false;
    let mut adobe = 255u8;
    let mut scans = 0usize;
    let mut budget = 256 * 1024 * 1024usize;
    for _ in 0..4096 {
        let tag = marker(bytes, &mut pos)?;
        if tag == 0xd9 {
            let rgba = render(&mut f, jfif, adobe)?;
            return Ok((f.width, f.height, rgba));
        }
        let data = segment(bytes, &mut pos)?;
        match tag {
            0xc0 | 0xc2 => {
                if f.width != 0 {
                    return Err("Multiple JPEG frames");
                }
                f = frame(data, tag == 0xc2)?;
            }
            0xc4 => tables.dht(data)?,
            0xdb => tables.dqt(data)?,
            0xdd => {
                if data.len() != 2 {
                    return Err("Invalid JPEG restart interval");
                }
                tables.restart = word(data, 0);
            }
            0xda => {
                scans += 1;
                if scans > 128 {
                    return Err("Too many JPEG scans");
                }
                let scan = scan_header(&mut f, &tables, data)?;
                pos = read_scan(&mut f, &tables, &scan, bytes, pos, &mut budget)?;
            }
            0xe0..=0xef | 0xfe => {
                if tag == 0xe0 && data.starts_with(b"JFIF\0") {
                    jfif = true;
                }
                if tag == 0xee && data.starts_with(b"Adobe") {
                    if data.len() < 12 || data[11] > 1 {
                        return Err("Unsupported Adobe JPEG color transform");
                    }
                    adobe = data[11];
                }
            }
            _ => return Err("Unsupported JPEG marker or encoding"),
        }
    }
    Err("Too many JPEG markers")
}

/// Decode a single baseline or progressive JPEG to opaque, row-major RGBA8.
pub fn decode(bytes: &[u8]) -> Result<(usize, usize, Vec<u8>), String> {
    match image(bytes) {
        Ok(output) => Ok(output),
        Err(message) => Err(String::from(message)),
    }
}
