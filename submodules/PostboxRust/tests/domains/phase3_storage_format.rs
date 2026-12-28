use super::*;

fn p3fmt_case(id: &str, op: Value, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, id, op, reads, json!([]));
    check(rows);
}

pub(super) fn check_observed(rows: Vec<Value>, normalize: impl Fn(&[Value]) -> Value) {
    assert_eq!(rows.len(), 1);
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        assert_eq!(replies.len(), 1);
        let reads = replies[0]["reads"].as_array().unwrap();
        replies[0]["reads"] = normalize(reads);
        compare(&want, &replies).unwrap_or_else(|err| panic!("{exe}: {err}"));
    }
}

fn p3fmt_observed(id: &str, op: Value, reads: Value, normalize: impl Fn(&[Value]) -> Value) {
    let mut rows = vec![];
    push(&mut rows, id, op, reads, json!([]));
    check_observed(rows, normalize);
}

fn hex_encode(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        use std::fmt::Write;
        let _ = write!(&mut out, "{b:02x}");
    }
    out
}

fn hex_decode(s: &str) -> Vec<u8> {
    assert_eq!(s.len() % 2, 0);
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

fn murmur3_32_postbox(input: &[u8]) -> i32 {
    const SEED: u32 = (-137_723_950i32) as u32;
    const C1: u32 = 0xcc9e_2d51;
    const C2: u32 = 0x1b87_3593;
    let mut h1 = SEED;
    let nblocks = input.len() / 4;
    for i in 0..nblocks {
        let mut k1 = u32::from_le_bytes(input[i * 4..i * 4 + 4].try_into().unwrap());
        k1 = k1.wrapping_mul(C1).rotate_left(15).wrapping_mul(C2);
        h1 ^= k1;
        h1 = h1.rotate_left(13).wrapping_mul(5).wrapping_add(0xe654_6b64);
    }
    let tail = &input[nblocks * 4..];
    let mut k1: u32 = 0;
    match tail.len() {
        3 => {
            k1 ^= (tail[2] as u32) << 16;
            k1 ^= (tail[1] as u32) << 8;
            k1 ^= tail[0] as u32;
            k1 = k1.wrapping_mul(C1).rotate_left(15).wrapping_mul(C2);
            h1 ^= k1;
        }
        2 => {
            k1 ^= (tail[1] as u32) << 8;
            k1 ^= tail[0] as u32;
            k1 = k1.wrapping_mul(C1).rotate_left(15).wrapping_mul(C2);
            h1 ^= k1;
        }
        1 => {
            k1 ^= tail[0] as u32;
            k1 = k1.wrapping_mul(C1).rotate_left(15).wrapping_mul(C2);
            h1 ^= k1;
        }
        _ => {}
    }
    h1 ^= input.len() as u32;
    h1 ^= h1 >> 16;
    h1 = h1.wrapping_mul(0x85eb_ca6b);
    h1 ^= h1 >> 13;
    h1 = h1.wrapping_mul(0xc2b2_ae35);
    h1 ^= h1 >> 16;
    h1 as i32
}

fn crc32_ieee(data: &[u8]) -> u32 {
    let mut crc: u32 = 0xffff_ffff;
    for &b in data {
        crc ^= b as u32;
        for _ in 0..8 {
            let mask = (crc & 1).wrapping_neg();
            crc = (crc >> 1) ^ (0xedb8_8320 & mask);
        }
    }
    !crc
}

fn md5_digest(data: &[u8]) -> [u8; 16] {
    const S: [u32; 64] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 5, 9, 14, 20, 5, 9, 14, 20, 5,
        9, 14, 20, 5, 9, 14, 20, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 6, 10,
        15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
    ];
    const K: [u32; 64] = [
        0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613,
        0xfd469501, 0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193,
        0xa679438e, 0x49b40821, 0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d,
        0x02441453, 0xd8a1e681, 0xe7d3fbc8, 0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed,
        0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a, 0xfffa3942, 0x8771f681, 0x6d9d6122,
        0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70, 0x289b7ec6, 0xeaa127fa,
        0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665, 0xf4292244,
        0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
        0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb,
        0xeb86d391,
    ];
    let mut msg = data.to_vec();
    let bit_len = (data.len() as u64).wrapping_mul(8);
    msg.push(0x80);
    while msg.len() % 64 != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&bit_len.to_le_bytes());

    let mut a0: u32 = 0x6745_2301;
    let mut b0: u32 = 0xefcd_ab89;
    let mut c0: u32 = 0x98ba_dcfe;
    let mut d0: u32 = 0x1032_5476;

    for chunk in msg.chunks_exact(64) {
        let mut m = [0u32; 16];
        for i in 0..16 {
            m[i] = u32::from_le_bytes(chunk[i * 4..i * 4 + 4].try_into().unwrap());
        }
        let (mut a, mut b, mut c, mut d) = (a0, b0, c0, d0);
        for i in 0..64 {
            let (f, g) = match i {
                0..=15 => ((b & c) | (!b & d), i),
                16..=31 => ((d & b) | (!d & c), (5 * i + 1) % 16),
                32..=47 => (b ^ c ^ d, (3 * i + 5) % 16),
                _ => (c ^ (b | !d), (7 * i) % 16),
            };
            let f = f.wrapping_add(a).wrapping_add(K[i]).wrapping_add(m[g]);
            a = d;
            d = c;
            c = b;
            b = b.wrapping_add(f.rotate_left(S[i]));
        }
        a0 = a0.wrapping_add(a);
        b0 = b0.wrapping_add(b);
        c0 = c0.wrapping_add(c);
        d0 = d0.wrapping_add(d);
    }
    let mut out = [0u8; 16];
    out[0..4].copy_from_slice(&a0.to_le_bytes());
    out[4..8].copy_from_slice(&b0.to_le_bytes());
    out[8..12].copy_from_slice(&c0.to_le_bytes());
    out[12..16].copy_from_slice(&d0.to_le_bytes());
    out
}

fn sha256(data: &[u8]) -> [u8; 32] {
    const K: [u32; 64] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4,
        0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe,
        0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f,
        0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
        0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc,
        0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
        0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116,
        0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7,
        0xc67178f2,
    ];
    let mut h: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
        0x5be0cd19,
    ];
    let mut msg = data.to_vec();
    let bit_len = (data.len() as u64).wrapping_mul(8);
    msg.push(0x80);
    while msg.len() % 64 != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&bit_len.to_be_bytes());

    for chunk in msg.chunks_exact(64) {
        let mut w = [0u32; 64];
        for i in 0..16 {
            w[i] = u32::from_be_bytes(chunk[i * 4..i * 4 + 4].try_into().unwrap());
        }
        for i in 16..64 {
            let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16]
                .wrapping_add(s0)
                .wrapping_add(w[i - 7])
                .wrapping_add(s1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hh] = h;
        for i in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let ch = (e & f) ^ ((!e) & g);
            let temp1 = hh
                .wrapping_add(s1)
                .wrapping_add(ch)
                .wrapping_add(K[i])
                .wrapping_add(w[i]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let temp2 = s0.wrapping_add(maj);
            hh = g;
            g = f;
            f = e;
            e = d.wrapping_add(temp1);
            d = c;
            c = b;
            b = a;
            a = temp1.wrapping_add(temp2);
        }
        let delta = [a, b, c, d, e, f, g, hh];
        for i in 0..8 {
            h[i] = h[i].wrapping_add(delta[i]);
        }
    }
    let mut out = [0u8; 32];
    for i in 0..8 {
        out[i * 4..i * 4 + 4].copy_from_slice(&h[i].to_be_bytes());
    }
    out
}

fn hmac_sha256(key: &[u8], data: &[u8]) -> [u8; 32] {
    let mut block = [0u8; 64];
    if key.len() > 64 {
        let hashed = sha256(key);
        block[..32].copy_from_slice(&hashed);
    } else {
        block[..key.len()].copy_from_slice(key);
    }
    let mut inner = Vec::with_capacity(64 + data.len());
    for b in block {
        inner.push(b ^ 0x36);
    }
    inner.extend_from_slice(data);
    let inner_hash = sha256(&inner);
    let mut outer = Vec::with_capacity(64 + 32);
    for b in block {
        outer.push(b ^ 0x5c);
    }
    outer.extend_from_slice(&inner_hash);
    sha256(&outer)
}

const AES_SBOX: [u8; 256] = [
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
];

fn aes_xtime(x: u8) -> u8 {
    (x << 1) ^ (if (x & 0x80) != 0 { 0x1b } else { 0 })
}

fn aes256_expand_key(key: &[u8; 32]) -> [[u8; 16]; 15] {
    let mut w = [[0u8; 4]; 60];
    for i in 0..8 {
        w[i].copy_from_slice(&key[i * 4..i * 4 + 4]);
    }
    const RCON: [u8; 8] = [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80];
    for i in 8..60 {
        let mut temp = w[i - 1];
        if i % 8 == 0 {
            temp = [
                AES_SBOX[temp[1] as usize] ^ RCON[i / 8 - 1],
                AES_SBOX[temp[2] as usize],
                AES_SBOX[temp[3] as usize],
                AES_SBOX[temp[0] as usize],
            ];
        } else if i % 8 == 4 {
            for b in &mut temp {
                *b = AES_SBOX[*b as usize];
            }
        }
        for j in 0..4 {
            w[i][j] = w[i - 8][j] ^ temp[j];
        }
    }
    let mut rk = [[0u8; 16]; 15];
    for r in 0..15 {
        for c in 0..4 {
            rk[r][c * 4..c * 4 + 4].copy_from_slice(&w[r * 4 + c]);
        }
    }
    rk
}

fn aes256_encrypt_block(rk: &[[u8; 16]; 15], input: &[u8; 16]) -> [u8; 16] {
    let mut s = *input;
    for i in 0..16 {
        s[i] ^= rk[0][i];
    }
    #[allow(clippy::needless_range_loop)]
    for round in 1..=14 {
        for b in &mut s {
            *b = AES_SBOX[*b as usize];
        }
        let t = s;
        s[1] = t[5];
        s[5] = t[9];
        s[9] = t[13];
        s[13] = t[1];
        s[2] = t[10];
        s[6] = t[14];
        s[10] = t[2];
        s[14] = t[6];
        s[3] = t[15];
        s[7] = t[3];
        s[11] = t[7];
        s[15] = t[11];
        if round < 14 {
            for c in 0..4 {
                let i = c * 4;
                let (a0, a1, a2, a3) = (s[i], s[i + 1], s[i + 2], s[i + 3]);
                let u = a0 ^ a1 ^ a2 ^ a3;
                s[i] ^= u ^ aes_xtime(a0 ^ a1);
                s[i + 1] ^= u ^ aes_xtime(a1 ^ a2);
                s[i + 2] ^= u ^ aes_xtime(a2 ^ a3);
                s[i + 3] ^= u ^ aes_xtime(a3 ^ a0);
            }
        }
        for i in 0..16 {
            s[i] ^= rk[round][i];
        }
    }
    s
}

fn aes256_ctr_apply(key: &[u8; 32], iv: &[u8; 16], data: &[u8], offset: u64) -> Vec<u8> {
    let rk = aes256_expand_key(key);
    let mut out = data.to_vec();
    let iv_low = u64::from_be_bytes(iv[8..16].try_into().unwrap());
    let mut pos = 0usize;
    while pos < out.len() {
        let abs = offset + pos as u64;
        let block_idx = abs / 16;
        let skip = (abs % 16) as usize;
        let mut ctr = *iv;
        ctr[8..16].copy_from_slice(&iv_low.wrapping_add(block_idx).to_be_bytes());
        let ks = aes256_encrypt_block(&rk, &ctr);
        let take = (16 - skip).min(out.len() - pos);
        for i in 0..take {
            out[pos + i] ^= ks[skip + i];
        }
        pos += take;
    }
    out
}

#[derive(Debug, Clone, PartialEq)]
enum PbVal {
    Int32(i32),
    Int64(i64),
    Bool(bool),
    Double(u64),
    String(Vec<u8>),
    Object(i32, Vec<u8>),
    Int32Array(Vec<i32>),
    Int64Array(Vec<i64>),
    ObjectArray(Vec<(i32, Vec<u8>)>),
    #[allow(clippy::type_complexity)]
    ObjectDict(Vec<((i32, Vec<u8>), (i32, Vec<u8>))>),
    Bytes(Vec<u8>),
    Nil,
    StringArray(Vec<Vec<u8>>),
    BytesArray(Vec<Vec<u8>>),
}

struct PbEnc {
    buf: Vec<u8>,
}

impl PbEnc {
    fn new() -> Self {
        Self { buf: Vec::new() }
    }

    fn key(&mut self, k: &str) {
        let kb = k.as_bytes();
        assert!(kb.len() <= 127);
        self.buf.push(kb.len() as u8);
        self.buf.extend_from_slice(kb);
    }

    fn i32(&mut self, k: &str, v: i32) {
        self.key(k);
        self.buf.push(0);
        self.buf.extend_from_slice(&v.to_le_bytes());
    }

    fn i64(&mut self, k: &str, v: i64) {
        self.key(k);
        self.buf.push(1);
        self.buf.extend_from_slice(&v.to_le_bytes());
    }

    fn bool(&mut self, k: &str, v: bool) {
        self.key(k);
        self.buf.push(2);
        self.buf.push(if v { 1 } else { 0 });
    }

    fn f64_bits(&mut self, k: &str, bits: u64) {
        self.key(k);
        self.buf.push(3);
        self.buf.extend_from_slice(&bits.to_le_bytes());
    }

    fn f64(&mut self, k: &str, v: f64) {
        self.f64_bits(k, v.to_bits());
    }

    fn string(&mut self, k: &str, s: &str) {
        self.key(k);
        self.buf.push(4);
        let b = s.as_bytes();
        self.buf.extend_from_slice(&(b.len() as i32).to_le_bytes());
        self.buf.extend_from_slice(b);
    }

    fn object(&mut self, k: &str, type_name: &str, inner: &[u8]) {
        self.key(k);
        self.buf.push(5);
        self.buf
            .extend_from_slice(&murmur3_32_postbox(type_name.as_bytes()).to_le_bytes());
        self.buf
            .extend_from_slice(&(inner.len() as i32).to_le_bytes());
        self.buf.extend_from_slice(inner);
    }

    fn root_object(&mut self, type_name: &str, inner: &[u8]) {
        self.object("_", type_name, inner);
    }

    fn i32_array(&mut self, k: &str, vals: &[i32]) {
        self.key(k);
        self.buf.push(6);
        self.buf
            .extend_from_slice(&(vals.len() as i32).to_le_bytes());
        for &v in vals {
            self.buf.extend_from_slice(&v.to_le_bytes());
        }
    }

    fn i64_array(&mut self, k: &str, vals: &[i64]) {
        self.key(k);
        self.buf.push(7);
        self.buf
            .extend_from_slice(&(vals.len() as i32).to_le_bytes());
        for &v in vals {
            self.buf.extend_from_slice(&v.to_le_bytes());
        }
    }

    fn object_array(&mut self, k: &str, items: &[(&str, Vec<u8>)]) {
        self.key(k);
        self.buf.push(8);
        self.buf
            .extend_from_slice(&(items.len() as i32).to_le_bytes());
        for (tn, inner) in items {
            self.buf
                .extend_from_slice(&murmur3_32_postbox(tn.as_bytes()).to_le_bytes());
            self.buf
                .extend_from_slice(&(inner.len() as i32).to_le_bytes());
            self.buf.extend_from_slice(inner);
        }
    }

    #[allow(clippy::type_complexity)]
    fn object_dict(&mut self, k: &str, pairs: &[((&str, Vec<u8>), (&str, Vec<u8>))]) {
        self.key(k);
        self.buf.push(9);
        self.buf
            .extend_from_slice(&(pairs.len() as i32).to_le_bytes());
        for ((kt, kb), (vt, vb)) in pairs {
            self.buf
                .extend_from_slice(&murmur3_32_postbox(kt.as_bytes()).to_le_bytes());
            self.buf.extend_from_slice(&(kb.len() as i32).to_le_bytes());
            self.buf.extend_from_slice(kb);
            self.buf
                .extend_from_slice(&murmur3_32_postbox(vt.as_bytes()).to_le_bytes());
            self.buf.extend_from_slice(&(vb.len() as i32).to_le_bytes());
            self.buf.extend_from_slice(vb);
        }
    }

    fn bytes(&mut self, k: &str, b: &[u8]) {
        self.key(k);
        self.buf.push(10);
        self.buf.extend_from_slice(&(b.len() as i32).to_le_bytes());
        self.buf.extend_from_slice(b);
    }

    fn nil(&mut self, k: &str) {
        self.key(k);
        self.buf.push(11);
    }

    fn string_array(&mut self, k: &str, vals: &[&str]) {
        self.key(k);
        self.buf.push(12);
        self.buf
            .extend_from_slice(&(vals.len() as i32).to_le_bytes());
        for s in vals {
            let b = s.as_bytes();
            self.buf.extend_from_slice(&(b.len() as i32).to_le_bytes());
            self.buf.extend_from_slice(b);
        }
    }

    fn bytes_array(&mut self, k: &str, vals: &[&[u8]]) {
        self.key(k);
        self.buf.push(13);
        self.buf
            .extend_from_slice(&(vals.len() as i32).to_le_bytes());
        for b in vals {
            self.buf.extend_from_slice(&(b.len() as i32).to_le_bytes());
            self.buf.extend_from_slice(b);
        }
    }

    fn finish(self) -> Vec<u8> {
        self.buf
    }
}

fn pb_parse_all(data: &[u8]) -> Vec<(String, PbVal)> {
    let mut out = Vec::new();
    let mut off = 0usize;
    let read_i32 = |d: &[u8], o: &mut usize| -> i32 {
        let v = i32::from_le_bytes(d[*o..*o + 4].try_into().unwrap());
        *o += 4;
        v
    };
    let read_i64 = |d: &[u8], o: &mut usize| -> i64 {
        let v = i64::from_le_bytes(d[*o..*o + 8].try_into().unwrap());
        *o += 8;
        v
    };
    while off < data.len() {
        let klen = data[off] as usize;
        off += 1;
        let key = std::str::from_utf8(&data[off..off + klen])
            .unwrap()
            .to_string();
        off += klen;
        let tag = data[off];
        off += 1;
        let val = match tag {
            0 => PbVal::Int32(read_i32(data, &mut off)),
            1 => PbVal::Int64(read_i64(data, &mut off)),
            2 => {
                let b = data[off] != 0;
                off += 1;
                PbVal::Bool(b)
            }
            3 => {
                let bits = u64::from_le_bytes(data[off..off + 8].try_into().unwrap());
                off += 8;
                PbVal::Double(bits)
            }
            4 => {
                let len = read_i32(data, &mut off) as usize;
                let s = data[off..off + len].to_vec();
                off += len;
                PbVal::String(s)
            }
            5 => {
                let th = read_i32(data, &mut off);
                let len = read_i32(data, &mut off) as usize;
                let inner = data[off..off + len].to_vec();
                off += len;
                PbVal::Object(th, inner)
            }
            6 => {
                let n = read_i32(data, &mut off) as usize;
                let mut v = Vec::with_capacity(n);
                for _ in 0..n {
                    v.push(read_i32(data, &mut off));
                }
                PbVal::Int32Array(v)
            }
            7 => {
                let n = read_i32(data, &mut off) as usize;
                let mut v = Vec::with_capacity(n);
                for _ in 0..n {
                    v.push(read_i64(data, &mut off));
                }
                PbVal::Int64Array(v)
            }
            8 => {
                let n = read_i32(data, &mut off) as usize;
                let mut v = Vec::with_capacity(n);
                for _ in 0..n {
                    let th = read_i32(data, &mut off);
                    let len = read_i32(data, &mut off) as usize;
                    let inner = data[off..off + len].to_vec();
                    off += len;
                    v.push((th, inner));
                }
                PbVal::ObjectArray(v)
            }
            9 => {
                let n = read_i32(data, &mut off) as usize;
                let mut v = Vec::with_capacity(n);
                for _ in 0..n {
                    let kth = read_i32(data, &mut off);
                    let klen = read_i32(data, &mut off) as usize;
                    let kb = data[off..off + klen].to_vec();
                    off += klen;
                    let vth = read_i32(data, &mut off);
                    let vlen = read_i32(data, &mut off) as usize;
                    let vb = data[off..off + vlen].to_vec();
                    off += vlen;
                    v.push(((kth, kb), (vth, vb)));
                }
                PbVal::ObjectDict(v)
            }
            10 => {
                let len = read_i32(data, &mut off) as usize;
                let b = data[off..off + len].to_vec();
                off += len;
                PbVal::Bytes(b)
            }
            11 => PbVal::Nil,
            12 => {
                let n = read_i32(data, &mut off) as usize;
                let mut v = Vec::with_capacity(n);
                for _ in 0..n {
                    let len = read_i32(data, &mut off) as usize;
                    v.push(data[off..off + len].to_vec());
                    off += len;
                }
                PbVal::StringArray(v)
            }
            13 => {
                let n = read_i32(data, &mut off) as usize;
                let mut v = Vec::with_capacity(n);
                for _ in 0..n {
                    let len = read_i32(data, &mut off) as usize;
                    v.push(data[off..off + len].to_vec());
                    off += len;
                }
                PbVal::BytesArray(v)
            }
            other => panic!("unknown ValueType tag {other}"),
        };
        out.push((key, val));
    }
    assert_eq!(off, data.len());
    out
}

fn leaf_bytes(k: i32, v: &str) -> Vec<u8> {
    let mut e = PbEnc::new();
    e.i32("k", k);
    e.string("v", v);
    e.finish()
}

fn codable_inner_bytes(code: i32, label: &str) -> Vec<u8> {
    let mut e = PbEnc::new();
    e.i32("code", code);
    e.string("label", label);
    e.finish()
}

fn fixture_peer_root(peer_id: i64, title: &str, assoc: Option<i64>, is_forum: bool) -> Vec<u8> {
    let mut inner = PbEnc::new();
    inner.i64("i", peer_id);
    inner.string("t", title);
    if let Some(a) = assoc {
        inner.i64("a", a);
    }
    inner.bool("o", false);
    inner.bool("f", is_forum);
    let mut root = PbEnc::new();
    root.root_object("FixturePeer", &inner.finish());
    root.finish()
}

fn notif_settings_root(muted: bool) -> Vec<u8> {
    let mut inner = PbEnc::new();
    inner.bool("m", muted);
    let mut root = PbEnc::new();
    root.root_object("P3FmtNotifSettings", &inner.finish());
    root.finish()
}

fn peer_id_i64(ns: u32, id: i64) -> i64 {
    if ns == 7 && id == 0 {
        return (0x7fff_ffffu64 << 32) as i64;
    }
    let raw: u64 = if id < 0 {
        (id as i32 as u32) as u64
    } else {
        id as u64
    };
    let low = raw & 0xffff_ffff;
    let high = (raw >> 32) & 0xffff_ffff;
    (((ns as u64 & 0x7) << 32) | (high << 35) | low) as i64
}

struct VbKey(Vec<u8>);

impl VbKey {
    fn new() -> Self {
        Self(Vec::new())
    }
    fn i8(mut self, v: i8) -> Self {
        self.0.push(v as u8);
        self
    }
    fn u8(mut self, v: u8) -> Self {
        self.0.push(v);
        self
    }
    fn u16_le(mut self, v: u16) -> Self {
        self.0.extend_from_slice(&v.to_le_bytes());
        self
    }
    fn i32_be(mut self, v: i32) -> Self {
        self.0.extend_from_slice(&v.to_be_bytes());
        self
    }
    fn u32_be(mut self, v: u32) -> Self {
        self.0.extend_from_slice(&v.to_be_bytes());
        self
    }
    fn i64_be(mut self, v: i64) -> Self {
        self.0.extend_from_slice(&v.to_be_bytes());
        self
    }
    fn bytes(mut self, b: &[u8]) -> Self {
        self.0.extend_from_slice(b);
        self
    }
    fn hex(self) -> String {
        hex_encode(&self.0)
    }
    fn successor(&self) -> Vec<u8> {
        let mut out = self.0.clone();
        for b in out.iter_mut().rev() {
            if *b != 0xff {
                *b += 1;
                break;
            } else {
                *b = 0;
            }
        }
        out
    }
    fn predecessor(&self) -> Vec<u8> {
        let mut out = self.0.clone();
        for i in (0..out.len()).rev() {
            if out[i] != 0 {
                out[i] -= 1;
                return out;
            } else if i == 0 {
                return self.0[..self.0.len() - 1].to_vec();
            } else {
                out[i] = 0xff;
            }
        }
        out
    }
}

fn encode_filemap_v2(truncation: Option<i64>, ranges: &[(i64, i64)]) -> Vec<u8> {
    let mut payload = Vec::new();
    payload.extend_from_slice(&truncation.unwrap_or(-1).to_le_bytes());
    for &(off, len) in ranges {
        payload.extend_from_slice(&off.to_le_bytes());
        payload.extend_from_slice(&len.to_le_bytes());
    }
    let crc = crc32_ieee(&payload);
    let mut out = Vec::with_capacity(12 + payload.len());
    out.extend_from_slice(&0x7bac_1487u32.to_le_bytes());
    out.extend_from_slice(&crc.to_le_bytes());
    out.extend_from_slice(&(ranges.len() as i32).to_le_bytes());
    out.extend_from_slice(&payload);
    out
}

fn encode_filemap_v1(truncation: Option<i32>, ranges: &[(i32, i32)]) -> Vec<u8> {
    let mut payload = Vec::new();
    payload.extend_from_slice(&truncation.unwrap_or(-1).to_le_bytes());
    for &(off, len) in ranges {
        payload.extend_from_slice(&off.to_le_bytes());
        payload.extend_from_slice(&len.to_le_bytes());
    }
    let crc = crc32_ieee(&payload);
    let mut out = Vec::with_capacity(8 + payload.len());
    out.extend_from_slice(&crc.to_le_bytes());
    out.extend_from_slice(&(ranges.len() as i32).to_le_bytes());
    out.extend_from_slice(&payload);
    out
}

fn decode_filemap_v2(raw: &[u8]) -> (Option<i64>, Vec<(i64, i64)>) {
    assert!(raw.len() >= 20);
    let magic = u32::from_le_bytes(raw[0..4].try_into().unwrap());
    assert_eq!(magic, 0x7bac_1487);
    let stored_crc = u32::from_le_bytes(raw[4..8].try_into().unwrap());
    let count = i32::from_le_bytes(raw[8..12].try_into().unwrap()) as usize;
    let payload = &raw[12..];
    assert_eq!(payload.len(), 8 + count * 16);
    assert_eq!(crc32_ieee(payload), stored_crc);
    let trunc_raw = i64::from_le_bytes(payload[0..8].try_into().unwrap());
    let trunc = if trunc_raw < 0 { None } else { Some(trunc_raw) };
    let mut ranges = Vec::with_capacity(count);
    for i in 0..count {
        let base = 8 + i * 16;
        let off = i64::from_le_bytes(payload[base..base + 8].try_into().unwrap());
        let len = i64::from_le_bytes(payload[base + 8..base + 16].try_into().unwrap());
        ranges.push((off, len));
    }
    (trunc, ranges)
}

fn mediabox_make_header(key_id: u32, master_key: &[u8; 32], iv: &[u8; 16]) -> (Vec<u8>, [u8; 32]) {
    assert_eq!(iv[8] & 0x80, 0);
    let enc_key = hmac_sha256(master_key, b"telegram.mediabox.v1.content");
    let mac_key = hmac_sha256(master_key, b"telegram.mediabox.v1.header");
    let mut hdr = Vec::with_capacity(64);
    hdr.extend_from_slice(b"TGMBENC1");
    hdr.push(1);
    hdr.extend_from_slice(&[0, 0, 0]);
    hdr.extend_from_slice(&key_id.to_le_bytes());
    hdr.extend_from_slice(iv);
    let mac = hmac_sha256(&mac_key, &hdr);
    hdr.extend_from_slice(&mac);
    (hdr, enc_key)
}

fn mediabox_make_marker(
    magic: &[u8; 8],
    key_id: u32,
    master_key: &[u8; 32],
    watermark: i64,
) -> Vec<u8> {
    let mig_key = hmac_sha256(master_key, b"telegram.mediabox.v1.migration");
    let mut body = Vec::with_capacity(56);
    body.extend_from_slice(magic);
    body.push(1);
    body.push(1);
    body.extend_from_slice(&[0, 0]);
    body.extend_from_slice(&key_id.to_le_bytes());
    body.extend_from_slice(&watermark.to_le_bytes());
    let mac = hmac_sha256(&mig_key, &body);
    body.extend_from_slice(&mac);
    body
}

#[test]
fn p3fmt_coding_all_14_value_type_tags_byte_parity() {
    let mut enc = PbEnc::new();
    enc.i32("i32", -1_234_567);
    enc.i64("i64", -9_000_000_000_000_000_001);
    enc.bool("bt", true);
    enc.bool("bf", false);
    enc.f64("dbl", 3.25);
    enc.string("str", "héllo");
    enc.object("obj", "P3FmtLeaf", &leaf_bytes(7, "ok"));
    enc.i32_array("i32a", &[-1, 0, 42]);
    enc.i64_array("i64a", &[-2, 99]);
    enc.object_array(
        "obja",
        &[
            ("P3FmtLeaf", leaf_bytes(1, "a")),
            ("P3FmtLeaf", leaf_bytes(2, "b")),
        ],
    );
    enc.object_dict(
        "dict",
        &[(
            ("P3FmtLeaf", leaf_bytes(10, "dk")),
            ("P3FmtLeaf", leaf_bytes(20, "dv")),
        )],
    );
    enc.bytes("bin", &[0xde, 0xad, 0xbe, 0xef]);
    enc.nil("nil");
    enc.string_array("stra", &["x", "", "é"]);
    enc.bytes_array("bina", &[&[0x01, 0x02], &[]]);
    let raw = enc.finish();
    let parsed = pb_parse_all(&raw);
    assert_eq!(parsed.len(), 15);
    assert_eq!(parsed[0], ("i32".into(), PbVal::Int32(-1_234_567)));
    assert_eq!(parsed[12], ("nil".into(), PbVal::Nil));
    assert_eq!(
        parsed[14],
        ("bina".into(), PbVal::BytesArray(vec![vec![1, 2], vec![]]))
    );
    let raw_hex = hex_encode(&raw);
    assert_eq!(hex_decode(&raw_hex), raw);
    let leaf_hash = murmur3_32_postbox(b"P3FmtLeaf");

    let mut rows = vec![];
    push(
        &mut rows,
        "P3FMT01",
        json!(["p3fmt", "coding_all_tags_encode"]),
        json!([raw_hex, leaf_hash]),
        json!([]),
    );
    push(
        &mut rows,
        "P3FMT01",
        json!(["p3fmt", "coding_all_tags_decode", raw_hex]),
        json!([
            -1_234_567,
            -9_000_000_000_000_000_001i64,
            true,
            false,
            3.25,
            "héllo",
            [7, "ok"],
            [-1, 0, 42],
            [-2, 99],
            [[1, "a"], [2, "b"]],
            [10, "dk", 20, "dv"],
            "deadbeef",
            true,
            ["x", "", "é"],
            ["0102", ""]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3fmt_coding_edge_values_and_bom_nul_ieee754() {
    let mut enc = PbEnc::new();
    enc.string("empty", "");
    enc.string("bom", "\u{feff}bom");
    enc.string("nul", "a\0b\0");
    enc.string("utf8", "é😀");
    enc.i32("i32min", i32::MIN);
    enc.i32("i32max", i32::MAX);
    enc.i64("i64min", i64::MIN);
    enc.i64("i64max", i64::MAX);
    enc.f64_bits("negz", (-0.0f64).to_bits());
    enc.f64_bits("pinf", f64::INFINITY.to_bits());
    enc.f64_bits("ninf", f64::NEG_INFINITY.to_bits());
    enc.f64_bits("sub", 1u64);
    enc.f64_bits("qnan", 0x7ff8_0000_0000_0000);
    enc.i32_array("ei32a", &[]);
    enc.i64_array("ei64a", &[]);
    enc.string_array("estra", &[]);
    enc.bytes_array("ebina", &[]);
    enc.object_array("eobja", &[]);
    enc.object_dict("edict", &[]);
    enc.bytes("ebin", &[]);
    enc.i32("", 9);
    let raw = enc.finish();
    let parsed = pb_parse_all(&raw);
    assert_eq!(parsed.len(), 21);
    assert_eq!(
        parsed[1],
        ("bom".into(), PbVal::String(b"\xef\xbb\xbfbom".to_vec()))
    );
    assert_eq!(
        parsed[8],
        ("negz".into(), PbVal::Double(0x8000_0000_0000_0000))
    );
    assert_eq!(parsed[20], ("".into(), PbVal::Int32(9)));
    let raw_hex = hex_encode(&raw);
    assert_eq!(hex_decode(&raw_hex), raw);

    let mut rows = vec![];
    push(
        &mut rows,
        "P3FMT02",
        json!(["p3fmt", "coding_edges_encode"]),
        json!([raw_hex]),
        json!([]),
    );
    push(
        &mut rows,
        "P3FMT02",
        json!(["p3fmt", "coding_edges_decode", raw_hex]),
        json!([
            "",
            "efbbbf626f6d",
            "61006200",
            "é😀",
            i32::MIN,
            i32::MAX,
            i64::MIN,
            i64::MAX,
            "8000000000000000",
            "7ff0000000000000",
            "fff0000000000000",
            "0000000000000001",
            true,
            "7ff8000000000000",
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            9
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3fmt_coding_root_object_and_murmurhash3_parity() {
    let mut root = PbEnc::new();
    root.root_object("P3FmtLeaf", &leaf_bytes(55, "root"));
    let root_bytes = root.finish();
    let parsed = pb_parse_all(&root_bytes);
    assert_eq!(
        parsed,
        vec![(
            "_".into(),
            PbVal::Object(murmur3_32_postbox(b"P3FmtLeaf"), leaf_bytes(55, "root"))
        )]
    );
    let names = [
        "",
        "a",
        "ab",
        "abc",
        "abcd",
        "abcde",
        "FixturePeer",
        "P3FmtLeaf",
    ];
    let hashes: Vec<i32> = names
        .iter()
        .map(|s| murmur3_32_postbox(s.as_bytes()))
        .collect();
    p3fmt_case(
        "P3FMT03",
        json!(["p3fmt", "coding_root_and_murmur"]),
        json!([hex_encode(&root_bytes), hashes, 55, "root"]),
    );
}

#[test]
fn p3fmt_adapted_codable_encoder_decoder_and_json_roundtrip() {
    let mut m = PbEnc::new();
    m.i32("i32", -7);
    m.i64("i64", 1_234_567_890_123);
    m.bool("flag", true);
    m.f64("dbl", -12.5);
    m.string("str", "\u{feff}hi");
    m.bytes("data", &[0xaa, 0xbb, 0xcc]);
    m.i32_array("i32s", &[1, -2]);
    m.i64_array("i64s", &[100, -200]);
    m.string_array("strs", &["one", "two"]);
    m.bytes_array("blobs", &[&[0x10], &[0x20, 0x30]]);
    m.object(
        "nested",
        "P3FmtCodableInner",
        &codable_inner_bytes(42, "in"),
    );
    m.object_array(
        "items",
        &[("P3FmtCodableInner", codable_inner_bytes(1, "x"))],
    );
    m.i32_array("emptyArr", &[]);
    let model_bytes = m.finish();
    assert_eq!(pb_parse_all(&model_bytes).len(), 13);
    let model_hex = hex_encode(&model_bytes);

    let mut nil_enc = PbEnc::new();
    nil_enc.i32("present", 5);
    nil_enc.nil("absent");
    let nil_hex = hex_encode(&nil_enc.finish());

    let mut dict_enc = PbEnc::new();
    dict_enc.object_dict(
        "map",
        &[(
            ("P3FmtCodableInner", codable_inner_bytes(3, "k")),
            ("P3FmtCodableInner", codable_inner_bytes(4, "v")),
        )],
    );
    let dict_hex = hex_encode(&dict_enc.finish());

    p3fmt_observed(
        "P3FMT04",
        json!([
            "p3fmt",
            "coding_adapted_roundtrip",
            model_hex,
            nil_hex,
            dict_hex
        ]),
        json!([model_hex, true, true, nil_hex, true, dict_hex, true]),
        |reads| {
            assert_eq!(reads.len(), 7);
            let model = json!([
                -7,
                1_234_567_890_123_i64,
                true,
                -12.5,
                "\u{feff}hi",
                "aabbcc",
                [1, -2],
                [100, -200],
                ["one", "two"],
                ["10", "2030"],
                [42, "in"],
                [[1, "x"]],
                []
            ]);
            json!([
                reads[0],
                reads[1] == model,
                reads[2] == model,
                reads[3],
                reads[4] == json!([5, null]),
                reads[5],
                reads[6] == json!([[[3, "k"], [4, "v"]]])
            ])
        },
    );
}

#[test]
fn p3fmt_valuebox_key_endianness_ops_and_peer_id_packing() {
    let key_hex = VbKey::new()
        .i8(-5)
        .u8(0xfe)
        .u16_le(0x1234)
        .i32_be(-0x0102_0304)
        .u32_be(0x89ab_cdef)
        .i64_be(0x0102_0304_0506_0708)
        .bytes(&[0xaa, 0xbb, 0xcc])
        .hex();
    let succ = hex_encode(&VbKey(vec![0x01, 0xff]).successor());
    let pred = hex_encode(&VbKey(vec![0x01, 0x00]).predecessor());
    let pred_zero = hex_encode(&VbKey(vec![0x00, 0x00]).predecessor());
    let rev = hex_encode(&[0xff, 0x01]);
    let peers = vec![
        peer_id_i64(0, 12345),
        peer_id_i64(1, 67890),
        peer_id_i64(2, 0x1_0000_0005),
        peer_id_i64(3, -42),
        peer_id_i64(7, 0),
    ];
    p3fmt_case(
        "P3FMT05",
        json!(["p3fmt", "vbkey_endianness_and_ops"]),
        json!([key_hex, succ, pred, pred_zero, rev, peers]),
    );
}

#[test]
fn p3fmt_tables_metadata_and_preferences_binary_schema() {
    let mut state_inner = PbEnc::new();
    state_inner.i32("s", 77);
    let mut state_root = PbEnc::new();
    state_root.root_object("P3FmtRawState", &state_inner.finish());
    let state_hex = hex_encode(&state_root.finish());

    let mut media_key_val = Vec::new();
    media_key_val.extend_from_slice(&0x0102_0304u32.to_le_bytes());
    for i in 0u8..32 {
        media_key_val.push(i);
    }

    let pref_key_hex = VbKey::new().i32_be(0x1122_3344).hex();

    let expected_pb = json!({
        "t0": {
            "sql": "CREATE TABLE t0 (key INTEGER PRIMARY KEY, value BLOB)",
            "rows": [
                [1, hex_encode(&25i32.to_le_bytes())],
                [2, state_hex],
                [3, hex_encode(&1i64.to_le_bytes())],
                [6, hex_encode(&12i32.to_le_bytes())],
                [7, "01"]
            ]
        },
        "t35": {
            "sql": "CREATE TABLE t35 (key BLOB PRIMARY KEY, value BLOB)",
            "rows": [
                [pref_key_hex, "cafebabe"]
            ]
        }
    });

    let expected_raw_meta = json!({
        "t0": {
            "sql": "CREATE TABLE t0 (key INTEGER PRIMARY KEY, value BLOB)",
            "rows": [
                [1, hex_encode(&25i32.to_le_bytes())],
                [2, state_hex],
                [4, hex_encode(&987_654_321i64.to_le_bytes())],
                [6, hex_encode(&12i32.to_le_bytes())],
                [7, "01"],
                [8, hex_encode(&media_key_val)]
            ]
        }
    });

    p3fmt_case(
        "P3FMT06",
        json!(["p3fmt", "tables_metadata_and_prefs"]),
        json!([expected_pb, expected_raw_meta]),
    );
}

#[test]
fn p3fmt_tables_peers_cached_data_and_notification_settings() {
    let p1 = peer_id_i64(0, 1001);
    let p2 = peer_id_i64(2, 2002);

    let p1_val = hex_encode(&fixture_peer_root(p1, "Alice", None, false));
    let p2_val = hex_encode(&fixture_peer_root(p2, "Channel", Some(p1), false));

    let mut cached_inner = PbEnc::new();
    cached_inner.i64_array("p", &[p2]);
    cached_inner.i64("ap", p2);
    cached_inner.i32("an", 0);
    cached_inner.i32("ai", 55);
    let mut cached_root = PbEnc::new();
    cached_root.root_object("FixtureCachedPeerData", &cached_inner.finish());
    let cached_val = hex_encode(&cached_root.finish());

    let cur_obj = notif_settings_root(true);
    let pend_obj = notif_settings_root(false);
    let mut notif_val = Vec::new();
    notif_val.extend_from_slice(&3i32.to_le_bytes());
    notif_val.extend_from_slice(&(cur_obj.len() as i32).to_le_bytes());
    notif_val.extend_from_slice(&cur_obj);
    notif_val.extend_from_slice(&(pend_obj.len() as i32).to_le_bytes());
    notif_val.extend_from_slice(&pend_obj);

    p3fmt_case(
        "P3FMT07",
        json!(["p3fmt", "tables_peers"]),
        json!([{
            "t2": {
                "sql": "CREATE TABLE t2 (key INTEGER PRIMARY KEY, value BLOB)",
                "rows": [
                    [p1, p1_val],
                    [p2, p2_val]
                ]
            },
            "t18": {
                "sql": "CREATE TABLE t18 (key INTEGER PRIMARY KEY, value BLOB)",
                "rows": [
                    [p1, cached_val]
                ]
            },
            "t19": {
                "sql": "CREATE TABLE t19 (key INTEGER PRIMARY KEY, value BLOB)",
                "rows": [
                    [p1, hex_encode(&notif_val)]
                ]
            }
        }]),
    );
}

#[test]
fn p3fmt_tables_message_history_index_metadata_and_fts5() {
    let p0 = peer_id_i64(0, 500);
    let t7_key = VbKey::new()
        .i64_be(p0)
        .i32_be(0)
        .i32_be(1_700_000_000)
        .i32_be(10)
        .hex();
    let mut t7_val = Vec::new();
    t7_val.push(0u8);
    t7_val.extend_from_slice(&42u32.to_le_bytes());
    t7_val.extend_from_slice(&0u32.to_le_bytes());
    let data_flags: u8 = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 5);
    t7_val.push(data_flags);
    t7_val.extend_from_slice(&9001i64.to_le_bytes());
    t7_val.extend_from_slice(&2u32.to_le_bytes());
    t7_val.extend_from_slice(&777i64.to_le_bytes());
    t7_val.extend_from_slice(&1u32.to_le_bytes());
    t7_val.extend_from_slice(&1u32.to_le_bytes());
    t7_val.extend_from_slice(&123i64.to_le_bytes());
    t7_val.extend_from_slice(&4u32.to_le_bytes());
    t7_val.extend_from_slice(&4u32.to_le_bytes());
    t7_val.push(0u8);
    t7_val.push(1u8);
    t7_val.extend_from_slice(&p0.to_le_bytes());
    let text = b"hello world";
    t7_val.extend_from_slice(&(text.len() as i32).to_le_bytes());
    t7_val.extend_from_slice(text);
    t7_val.extend_from_slice(&0i32.to_le_bytes());
    t7_val.extend_from_slice(&0i32.to_le_bytes());
    t7_val.extend_from_slice(&0i32.to_le_bytes());
    t7_val.extend_from_slice(&0i32.to_le_bytes());

    let t4_key = VbKey::new().i64_be(p0).i32_be(0).i32_be(10).hex();
    let mut t4_val = Vec::new();
    t4_val.push(2u8);
    t4_val.extend_from_slice(&1_700_000_000i32.to_le_bytes());

    let t10_chatlist_init_key = VbKey::new().i8(0).hex();
    let t10_next_stable_key = VbKey::new().i8(3).hex();
    let t10_should_reindex_key = VbKey::new().i8(8).hex();
    let t10_should_reindex_state_key = VbKey::new().i8(10).hex();
    let mut t10_rows = [
        (t10_chatlist_init_key, String::new()),
        (t10_next_stable_key, hex_encode(&2u32.to_le_bytes())),
        (t10_should_reindex_key, String::new()),
        (
            t10_should_reindex_state_key,
            hex_encode(&2i32.to_le_bytes()),
        ),
    ];
    t10_rows.sort_by(|a, b| a.0.cmp(&b.0));

    let fts_collection = format!("p{}", p0 as u64);
    let fts_item = format!("p{}a0b10", p0 as u64);

    p3fmt_case(
        "P3FMT08",
        json!(["p3fmt", "tables_message_history"]),
        json!([{
            "t7": {
                "sql": "CREATE TABLE t7 (key BLOB PRIMARY KEY, value BLOB)",
                "rows": [[t7_key, hex_encode(&t7_val)]]
            },
            "t4": {
                "sql": "CREATE TABLE t4 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [[t4_key, hex_encode(&t4_val)]]
            },
            "t10": {
                "sql": "CREATE TABLE t10 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": t10_rows.iter().map(|(k, v)| json!([k, v])).collect::<Vec<_>>()
            },
            "ft41": {
                "sql": "CREATE VIRTUAL TABLE ft41 USING fts5(collectionId, itemId, contents, tags)",
                "rows": [[fts_collection, fts_item, "hello world", "t4"]]
            },
            "__meta_fulltext_tables": {
                "sql": "CREATE TABLE __meta_fulltext_tables (name INTEGER)",
                "rows": [[41]]
            }
        }]),
    );
}

#[test]
fn p3fmt_tables_hole_index_and_history_anchor_binary_schema() {
    let p0 = peer_id_i64(0, 600);
    let p1 = peer_id_i64(0, 601);

    let hole_all_key = VbKey::new().i64_be(p0).i32_be(0).u32_be(0).i32_be(20).hex();
    let hole_tag_key = VbKey::new().i64_be(p0).i32_be(0).u32_be(8).i32_be(40).hex();

    let anchor0_key = VbKey::new().i64_be(p0).i32_be(0).hex();
    let mut anchor0_val = vec![1u8];
    anchor0_val.extend_from_slice(&99i32.to_le_bytes());

    let anchor1_key = VbKey::new().i64_be(p1).i32_be(0).hex();
    let anchor1_val = vec![0u8];

    p3fmt_case(
        "P3FMT09",
        json!(["p3fmt", "tables_holes_and_anchor"]),
        json!([{
            "t56": {
                "sql": "CREATE TABLE t56 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [
                    [hole_all_key, hex_encode(&10i32.to_le_bytes())],
                    [hole_tag_key, hex_encode(&30i32.to_le_bytes())]
                ]
            },
            "t89": {
                "sql": "CREATE TABLE t89 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [
                    [anchor0_key, hex_encode(&anchor0_val)],
                    [anchor1_key, hex_encode(&anchor1_val)]
                ]
            }
        }]),
    );
}

#[test]
fn p3fmt_tables_tags_global_tags_and_thread_index_schemas() {
    let p0 = peer_id_i64(2, 700);
    let ts = 1_700_000_100i32;

    let t12_key = VbKey::new()
        .i64_be(p0)
        .u32_be(4)
        .i32_be(0)
        .i32_be(ts)
        .i32_be(15)
        .hex();
    let t39_key = VbKey::new()
        .u32_be(2)
        .i32_be(ts)
        .i32_be(0)
        .i32_be(15)
        .i64_be(p0)
        .hex();
    let t62_key = VbKey::new()
        .i64_be(p0)
        .i64_be(500)
        .i32_be(0)
        .i32_be(ts)
        .i32_be(15)
        .hex();
    let t72_key = VbKey::new().i64_be(p0).i64_be(500).hex();
    let mut t72_val = Vec::new();
    t72_val.extend_from_slice(&0i32.to_le_bytes());
    t72_val.extend_from_slice(&15i32.to_le_bytes());
    t72_val.extend_from_slice(&ts.to_le_bytes());

    let t73_key = VbKey::new()
        .i64_be(p0)
        .i32_be(ts)
        .i64_be(500)
        .i32_be(0)
        .i32_be(15)
        .hex();
    let mut summary_enc = PbEnc::new();
    summary_enc.i32("u", 3);
    summary_enc.bool("mu", true);
    summary_enc.i32("m", 1_800_000_000);
    summary_enc.i32("or", 10);
    let mut info_enc = PbEnc::new();
    info_enc.bytes("d", &[0x11, 0x22]);
    info_enc.object("s", "Summary", &summary_enc.finish());
    let t73_val = hex_encode(&info_enc.finish());

    p3fmt_case(
        "P3FMT10",
        json!(["p3fmt", "tables_tags_and_threads"]),
        json!([{
            "t12": {
                "sql": "CREATE TABLE t12 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [[t12_key, ""]]
            },
            "t39": {
                "sql": "CREATE TABLE t39 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [[t39_key, "00"]]
            },
            "t62": {
                "sql": "CREATE TABLE t62 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [[t62_key, ""]]
            },
            "t72": {
                "sql": "CREATE TABLE t72 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [[t72_key, hex_encode(&t72_val)]]
            },
            "t73": {
                "sql": "CREATE TABLE t73 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [[t73_key, t73_val]]
            }
        }]),
    );
}

#[test]
fn p3fmt_tables_read_state_and_message_counters_index_schemas() {
    let p0 = peer_id_i64(0, 800);
    let p1 = peer_id_i64(0, 801);

    let mut rs0 = Vec::new();
    rs0.extend_from_slice(&1i32.to_le_bytes());
    rs0.extend_from_slice(&0i32.to_le_bytes());
    rs0.push(0u8);
    rs0.extend_from_slice(&10i32.to_le_bytes());
    rs0.extend_from_slice(&12i32.to_le_bytes());
    rs0.extend_from_slice(&15i32.to_le_bytes());
    rs0.extend_from_slice(&3i32.to_le_bytes());
    rs0.extend_from_slice(&1i32.to_le_bytes());

    let mut rs1 = Vec::new();
    rs1.extend_from_slice(&1i32.to_le_bytes());
    rs1.extend_from_slice(&0i32.to_le_bytes());
    rs1.push(1u8);
    rs1.extend_from_slice(&1000i32.to_le_bytes());
    rs1.extend_from_slice(&p1.to_le_bytes());
    rs1.extend_from_slice(&0i32.to_le_bytes());
    rs1.extend_from_slice(&5i32.to_le_bytes());
    rs1.extend_from_slice(&1005i32.to_le_bytes());
    rs1.extend_from_slice(&p1.to_le_bytes());
    rs1.extend_from_slice(&0i32.to_le_bytes());
    rs1.extend_from_slice(&6i32.to_le_bytes());
    rs1.extend_from_slice(&2i32.to_le_bytes());
    rs1.extend_from_slice(&0i32.to_le_bytes());

    let peer_prefix = VbKey::new().i64_be(p0).i64_be(0).u8(0).i32_be(1).0;
    let thread_prefix = VbKey::new().i64_be(p0).i64_be(77).u8(1).i32_be(2).0;

    let mut stats_peer = Vec::new();
    stats_peer.extend_from_slice(&4i32.to_le_bytes());
    stats_peer.extend_from_slice(&2i32.to_le_bytes());
    stats_peer.extend_from_slice(&10i32.to_le_bytes());
    stats_peer.push(1u8);
    stats_peer.extend_from_slice(&4i32.to_le_bytes());

    let mut stats_thread = Vec::new();
    stats_thread.extend_from_slice(&1i32.to_le_bytes());
    stats_thread.extend_from_slice(&0i32.to_le_bytes());
    stats_thread.extend_from_slice(&0i32.to_le_bytes());
    stats_thread.push(0u8);
    stats_thread.extend_from_slice(&1i32.to_le_bytes());

    let mut t86_rows = [
        (hex_encode(&peer_prefix), hex_encode(&stats_peer)),
        (hex_encode(&thread_prefix), hex_encode(&stats_thread)),
    ];
    t86_rows.sort_by(|a, b| a.0.cmp(&b.0));

    let id_key = |prefix: &[u8], id: i32| VbKey::new().bytes(prefix).i32_be(id).hex();
    let mut t87_rows = [
        (id_key(&peer_prefix, 10), "01".to_string()),
        (id_key(&peer_prefix, 20), "01".to_string()),
    ];
    t87_rows.sort_by(|a, b| a.0.cmp(&b.0));

    let mut t88_rows = [
        (id_key(&peer_prefix, 31), hex_encode(&100i32.to_le_bytes())),
        (id_key(&thread_prefix, 1), hex_encode(&50i32.to_le_bytes())),
    ];
    t88_rows.sort_by(|a, b| a.0.cmp(&b.0));

    p3fmt_case(
        "P3FMT11",
        json!(["p3fmt", "tables_readstate_and_counters"]),
        json!([{
            "t14": {
                "sql": "CREATE TABLE t14 (key INTEGER PRIMARY KEY, value BLOB)",
                "rows": [
                    [p0, hex_encode(&rs0)],
                    [p1, hex_encode(&rs1)]
                ]
            },
            "t86": {
                "sql": "CREATE TABLE t86 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": t86_rows.iter().map(|(k, v)| json!([k, v])).collect::<Vec<_>>()
            },
            "t87": {
                "sql": "CREATE TABLE t87 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": t87_rows.iter().map(|(k, v)| json!([k, v])).collect::<Vec<_>>()
            },
            "t88": {
                "sql": "CREATE TABLE t88 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": t88_rows.iter().map(|(k, v)| json!([k, v])).collect::<Vec<_>>()
            }
        }]),
    );
}

#[test]
fn p3fmt_tables_chat_list_and_chat_list_index_binary_schema() {
    let p0 = peer_id_i64(0, 900);
    let p1 = peer_id_i64(0, 901);
    let p2 = peer_id_i64(0, 902);

    let pin_key_val: u16 = u16::MAX - 1 - 2;
    let t9_p0_key = VbKey::new()
        .i32_be(0)
        .u16_le(pin_key_val)
        .i32_be(1_700_001_000)
        .i8(0)
        .i32_be(5)
        .i64_be(p0)
        .i8(1)
        .hex();
    let mut t9_p0_val = Vec::new();
    t9_p0_val.extend_from_slice(&0i32.to_le_bytes());
    t9_p0_val.extend_from_slice(&5i32.to_le_bytes());
    t9_p0_val.extend_from_slice(&1_700_001_000i32.to_le_bytes());

    let t9_p1_key = VbKey::new()
        .i32_be(0)
        .u16_le(0)
        .i32_be(1_700_002_000)
        .i8(0)
        .i32_be(8)
        .i64_be(p1)
        .i8(1)
        .hex();
    let mut t9_p1_val = Vec::new();
    t9_p1_val.extend_from_slice(&0i32.to_le_bytes());
    t9_p1_val.extend_from_slice(&8i32.to_le_bytes());
    t9_p1_val.extend_from_slice(&1_700_002_000i32.to_le_bytes());

    let t9_hole_key = VbKey::new()
        .i32_be(0)
        .u16_le(0)
        .i32_be(1_699_999_999)
        .i8(0)
        .i32_be(1)
        .i64_be(p1)
        .i8(2)
        .hex();

    let mut t9_rows = [
        (t9_p0_key, hex_encode(&t9_p0_val)),
        (t9_p1_key, hex_encode(&t9_p1_val)),
        (t9_hole_key, String::new()),
    ];
    t9_rows.sort_by(|a, b| a.0.cmp(&b.0));

    let mut idx0 = Vec::new();
    idx0.push(1u8);
    idx0.extend_from_slice(&0i32.to_le_bytes());
    idx0.extend_from_slice(&5i32.to_le_bytes());
    idx0.extend_from_slice(&1_700_001_000i32.to_le_bytes());
    idx0.push(1u8);
    idx0.extend_from_slice(&pin_key_val.to_le_bytes());
    idx0.push(1u8);
    idx0.extend_from_slice(&1_700_000_500i32.to_le_bytes());
    idx0.extend_from_slice(&0i32.to_le_bytes());

    let mut idx1 = Vec::new();
    idx1.push(1u8);
    idx1.extend_from_slice(&0i32.to_le_bytes());
    idx1.extend_from_slice(&8i32.to_le_bytes());
    idx1.extend_from_slice(&1_700_002_000i32.to_le_bytes());
    idx1.push(1u8);
    idx1.extend_from_slice(&0u16.to_le_bytes());
    idx1.push(0u8);
    idx1.extend_from_slice(&0i32.to_le_bytes());

    let idx2 = vec![0u8, 0u8];

    p3fmt_case(
        "P3FMT12",
        json!(["p3fmt", "tables_chatlist"]),
        json!([{
            "t9": {
                "sql": "CREATE TABLE t9 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": t9_rows.iter().map(|(k, v)| json!([k, v])).collect::<Vec<_>>()
            },
            "t8": {
                "sql": "CREATE TABLE t8 (key INTEGER PRIMARY KEY, value BLOB)",
                "rows": [
                    [p0, hex_encode(&idx0)],
                    [p1, hex_encode(&idx1)],
                    [p2, hex_encode(&idx2)]
                ]
            }
        }]),
    );
}

#[test]
fn p3fmt_tables_item_cache_ordered_and_unordered_lists() {
    let t25_key = VbKey::new().i8(0).i8(3).i32_be(0x0a0b_0c0d).hex();

    let t38_idx0 = VbKey::new().u8(0).i32_be(7).u32_be(0).hex();
    let t38_idx1 = VbKey::new().u8(0).i32_be(7).u32_be(1).hex();
    let t38_rev0 = VbKey::new().u8(1).i32_be(7).bytes(&[0x01, 0x02]).hex();
    let t38_rev1 = VbKey::new().u8(1).i32_be(7).bytes(&[0x03, 0x04]).hex();

    let t37_k0 = VbKey::new().i32_be(7).bytes(&[0x01, 0x02]).hex();
    let t37_k1 = VbKey::new().i32_be(7).bytes(&[0x03, 0x04]).hex();

    let t42_meta_key = VbKey::new().u8(0).bytes(&[0x55, 0x66]).hex();
    let mut meta_inner = PbEnc::new();
    meta_inner.i32("r", 5);
    let mut meta_root = PbEnc::new();
    meta_root.root_object("P3FmtUnorderedMeta", &meta_inner.finish());

    let t42_entry_key = VbKey::new().u8(1).bytes(&[0x55, 0x66, 0x77, 0x88]).hex();
    let mut entry_root = PbEnc::new();
    entry_root.root_object("P3FmtLeaf", &leaf_bytes(9, "u"));
    let mut t42_entry_val = Vec::new();
    t42_entry_val.extend_from_slice(&0x0102_0304_0506_0708i64.to_le_bytes());
    t42_entry_val.extend_from_slice(&entry_root.finish());

    p3fmt_case(
        "P3FMT13",
        json!(["p3fmt", "tables_caches_and_lists"]),
        json!([{
            "t25": {
                "sql": "CREATE TABLE t25 (key BLOB PRIMARY KEY, value BLOB)",
                "rows": [[t25_key, "dead"]]
            },
            "t38": {
                "sql": "CREATE TABLE t38 (key BLOB PRIMARY KEY, value BLOB)",
                "rows": [
                    [t38_idx0, "0102"],
                    [t38_idx1, "0304"],
                    [t38_rev0, hex_encode(&0u32.to_le_bytes())],
                    [t38_rev1, hex_encode(&1u32.to_le_bytes())]
                ]
            },
            "t37": {
                "sql": "CREATE TABLE t37 (key BLOB PRIMARY KEY, value BLOB)",
                "rows": [
                    [t37_k0, "aa"],
                    [t37_k1, "bbcc"]
                ]
            },
            "t42": {
                "sql": "CREATE TABLE t42 (key BLOB PRIMARY KEY, value BLOB)",
                "rows": [
                    [t42_meta_key, hex_encode(&meta_root.finish())],
                    [t42_entry_key, hex_encode(&t42_entry_val)]
                ]
            }
        }]),
    );
}

#[test]
fn p3fmt_tables_pending_message_actions_and_peer_operation_log() {
    let p0 = peer_id_i64(0, 1100);

    let t46_fwd_key = VbKey::new()
        .u8(0)
        .i64_be(p0)
        .i32_be(0)
        .i32_be(33)
        .u32_be(0)
        .hex();
    let mut act_root = PbEnc::new();
    act_root.root_object("FixturePendingRead", &[]);
    let t46_rev_key = VbKey::new()
        .u8(1)
        .u32_be(0)
        .i64_be(p0)
        .i32_be(0)
        .i32_be(33)
        .hex();

    let t45_pn_key = VbKey::new().u8(0).i64_be(p0).i32_be(0).hex();
    let t45_pna_key = VbKey::new().u8(1).i64_be(p0).i32_be(0).u32_be(0).hex();

    let t31_key = VbKey::new().i64_be(p0).u8(4).i32_be(0).hex();
    let mut op_root = PbEnc::new();
    op_root.root_object("P3FmtLeaf", &leaf_bytes(88, "op"));
    let op_root_bytes = op_root.finish();
    let mut t31_val = Vec::new();
    t31_val.push(1u8);
    t31_val.extend_from_slice(&1i32.to_le_bytes());
    t31_val.extend_from_slice(&(op_root_bytes.len() as i32).to_le_bytes());
    t31_val.extend_from_slice(&op_root_bytes);

    let t29_local_key = VbKey::new().i8(0).i64_be(p0).u8(4).hex();
    let t29_merged_key = VbKey::new().i8(1).hex();

    let t30_key = VbKey::new().u8(4).i32_be(1).hex();
    let mut t30_val = Vec::new();
    t30_val.extend_from_slice(&p0.to_le_bytes());
    t30_val.extend_from_slice(&0i32.to_le_bytes());

    p3fmt_case(
        "P3FMT14",
        json!(["p3fmt", "tables_pending_and_oplog"]),
        json!([{
            "t46": {
                "sql": "CREATE TABLE t46 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [
                    [t46_fwd_key, hex_encode(&act_root.finish())],
                    [t46_rev_key, ""]
                ]
            },
            "t45": {
                "sql": "CREATE TABLE t45 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [
                    [t45_pn_key, hex_encode(&1i32.to_le_bytes())],
                    [t45_pna_key, hex_encode(&1i32.to_le_bytes())]
                ]
            },
            "t31": {
                "sql": "CREATE TABLE t31 (key BLOB PRIMARY KEY, value BLOB)",
                "rows": [[t31_key, hex_encode(&t31_val)]]
            },
            "t29": {
                "sql": "CREATE TABLE t29 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [
                    [t29_local_key, hex_encode(&1i32.to_le_bytes())],
                    [t29_merged_key, hex_encode(&2i32.to_le_bytes())]
                ]
            },
            "t30": {
                "sql": "CREATE TABLE t30 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [[t30_key, hex_encode(&t30_val)]]
            }
        }]),
    );
}

#[test]
fn p3fmt_tables_story_items_top_and_story_states_schemas() {
    let p0 = peer_id_i64(0, 1200);

    let s7_key = VbKey::new().i64_be(p0).i32_be(7).hex();
    let mut s7_val = Vec::new();
    s7_val.extend_from_slice(&0xabcd_1235u32.to_le_bytes());
    s7_val.extend_from_slice(&3i32.to_le_bytes());
    s7_val.extend_from_slice(&[0x10, 0x20, 0x30]);
    s7_val.extend_from_slice(&1_700_050_000i32.to_le_bytes());
    s7_val.push(1u8);

    let s9_key = VbKey::new().i64_be(p0).i32_be(9).hex();
    let mut s9_val = Vec::new();
    s9_val.extend_from_slice(&0xabcd_1235u32.to_le_bytes());
    s9_val.extend_from_slice(&1i32.to_le_bytes());
    s9_val.push(0x40);
    s9_val.extend_from_slice(&0i32.to_le_bytes());
    s9_val.push(2u8);

    let top_key = VbKey::new().i64_be(p0).hex();
    let mut top_val = Vec::new();
    top_val.push(100u8);
    top_val.extend_from_slice(&9i32.to_le_bytes());
    top_val.push(3u8);

    let gen_local_key = VbKey::new().u8(0).hex();
    let gen_sub_key = VbKey::new().u8(1).i32_be(1).hex();

    let peer_state_key = VbKey::new().u8(2).i64_be(p0).hex();
    let mut peer_state_val = Vec::new();
    peer_state_val.push(100u8);
    peer_state_val.extend_from_slice(&2i32.to_le_bytes());
    peer_state_val.extend_from_slice(&[0x01, 0x02]);
    peer_state_val.extend_from_slice(&7i32.to_le_bytes());

    p3fmt_case(
        "P3FMT15",
        json!(["p3fmt", "tables_stories"]),
        json!([{
            "t69": {
                "sql": "CREATE TABLE t69 (key BLOB PRIMARY KEY, value BLOB)",
                "rows": [
                    [s7_key, hex_encode(&s7_val)],
                    [s9_key, hex_encode(&s9_val)]
                ]
            },
            "t80": {
                "sql": "CREATE TABLE t80 (key BLOB PRIMARY KEY, value BLOB)",
                "rows": [[top_key, hex_encode(&top_val)]]
            },
            "t65": {
                "sql": "CREATE TABLE t65 (key BLOB PRIMARY KEY, value BLOB)",
                "rows": [
                    [gen_local_key, "abcd"],
                    [gen_sub_key, "ef"]
                ]
            },
            "t79": {
                "sql": "CREATE TABLE t79 (key BLOB PRIMARY KEY, value BLOB)",
                "rows": [[peer_state_key, hex_encode(&peer_state_val)]]
            }
        }]),
    );
}

#[test]
fn p3fmt_sqlite_plaintext_header_and_wal_file_format() {
    let mut expected_sqlite_24 = Vec::new();
    expected_sqlite_24.extend_from_slice(b"SQLite format 3\0");
    expected_sqlite_24.extend_from_slice(&4096u16.to_be_bytes());
    expected_sqlite_24.push(2);
    expected_sqlite_24.push(2);
    expected_sqlite_24.push(0);
    expected_sqlite_24.push(64);
    expected_sqlite_24.push(32);
    expected_sqlite_24.push(32);

    let expected_user_version = hex_encode(&4u32.to_be_bytes());

    let mut expected_wal_16 = Vec::new();
    expected_wal_16.extend_from_slice(&0x377f_0682u32.to_be_bytes());
    expected_wal_16.extend_from_slice(&3_007_000u32.to_be_bytes());
    expected_wal_16.extend_from_slice(&4096u32.to_be_bytes());
    expected_wal_16.extend_from_slice(&0u32.to_be_bytes());

    p3fmt_observed(
        "P3FMT16",
        json!(["p3fmt", "sqlite_plaintext_and_wal_headers"]),
        json!([
            hex_encode(&expected_sqlite_24),
            expected_user_version,
            true,
            "377f0682",
            hex_encode(&expected_wal_16),
            true,
            true,
            true,
            true
        ]),
        |reads| {
            assert_eq!(reads.len(), 2);
            let db = hex_decode(reads[0].as_str().unwrap());
            let wal = hex_decode(reads[1].as_str().unwrap());
            let wal_has_frames = wal.len() >= 32 + 24;
            assert!(wal_has_frames, "WAL header or first frame is missing");
            let be = |bytes: &[u8]| u32::from_be_bytes(bytes.try_into().unwrap());
            let word = |bytes: &[u8]| {
                let bytes = bytes.try_into().unwrap();
                if wal[3] == 0x83 {
                    u32::from_be_bytes(bytes)
                } else {
                    u32::from_le_bytes(bytes)
                }
            };
            let (mut first, mut second) = (0_u32, 0_u32);
            for pair in wal[..24].chunks_exact(8) {
                first = first.wrapping_add(word(&pair[..4])).wrapping_add(second);
                second = second.wrapping_add(word(&pair[4..])).wrapping_add(first);
            }
            let stored = (be(&wal[24..28]), be(&wal[28..32]));
            json!([
                hex_encode(&db[..24]),
                hex_encode(&db[60..64]),
                wal_has_frames,
                hex_encode(&wal[..4]),
                hex_encode(&wal[..16]),
                (first, second) == stored,
                be(&wal[32..36]) >= 1,
                i64::from(be(&wal[36..40])) >= 0,
                wal[16..24] == wal[40..48]
            ])
        },
    );
}

#[test]
fn p3fmt_sqlcipher_encrypted_header_and_non_plaintext_pages() {
    let mut expected_hdr_24 = Vec::new();
    expected_hdr_24.extend_from_slice(b"SQLite format 3\0");
    expected_hdr_24.extend_from_slice(&4096u16.to_be_bytes());
    expected_hdr_24.push(2);
    expected_hdr_24.push(2);
    expected_hdr_24.push(80);
    expected_hdr_24.push(64);
    expected_hdr_24.push(32);
    expected_hdr_24.push(32);

    p3fmt_observed(
        "P3FMT17",
        json!(["p3fmt", "sqlite_encrypted_header_and_ciphertext"]),
        json!([
            hex_encode(&expected_hdr_24),
            true,
            false,
            false,
            26,
            0,
            true
        ]),
        |reads| {
            assert_eq!(reads.len(), 4);
            let db = hex_decode(reads[0].as_str().unwrap());
            json!([
                hex_encode(&db[..24]),
                db.len() >= 4096 && db.len() % 4096 == 0,
                db.windows(b"POSTBOX_SECRET_MARKER_9876543210".len())
                    .any(|window| window == b"POSTBOX_SECRET_MARKER_9876543210"),
                db.windows(b"CREATE TABLE".len())
                    .any(|window| window == b"CREATE TABLE"),
                reads[1].as_i64().unwrap_or(-1),
                reads[2].as_i64().unwrap_or(-1),
                reads[3] == json!(["current"])
            ])
        },
    );
}

#[test]
fn p3fmt_sqlcipher_reencryption_and_key_rotation_byte_transition() {
    let mut expected_hdr_18 = Vec::new();
    expected_hdr_18.extend_from_slice(b"SQLite format 3\0");
    expected_hdr_18.extend_from_slice(&4096u16.to_be_bytes());

    p3fmt_observed(
        "P3FMT18",
        json!(["p3fmt", "sqlite_reencryption_transition"]),
        json!([
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            hex_encode(&expected_hdr_18),
            26,
            "123456789abcdef0"
        ]),
        |reads| {
            assert_eq!(reads.len(), 12);
            let plain = hex_decode(reads[7].as_str().unwrap());
            let encrypted = hex_decode(reads[8].as_str().unwrap());
            let rotated = hex_decode(reads[9].as_str().unwrap());
            json!([
                reads[0] == json!(["migrated", ["plaintext"]]),
                reads[1] == json!(["migrated", ["previous"]]),
                reads[2] == true,
                reads[3] == true,
                !reads[4].as_bool().unwrap(),
                reads[5] == true,
                !reads[6].as_bool().unwrap(),
                plain.iter().skip(32).ne(encrypted.iter().skip(32)),
                encrypted.iter().skip(32).ne(rotated.iter().skip(32)),
                hex_encode(&rotated[..18]),
                reads[10].as_i64().unwrap_or(-1),
                reads[11]
            ])
        },
    );
}

#[test]
fn p3fmt_mediabox_file_cipher_aes256_ctr_hmac_interop() {
    let key_id: u32 = 0x1122_3344;
    let mut master_key = [0u8; 32];
    for (i, b) in master_key.iter_mut().enumerate() {
        *b = (i as u8).wrapping_mul(7).wrapping_add(3);
    }
    let iv: [u8; 16] = [
        0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80, 0x7f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
        0xfe,
    ];
    let plaintext: Vec<u8> = (0..96u8)
        .map(|i| i.wrapping_mul(13).wrapping_add(5))
        .collect();
    let (header, enc_key) = mediabox_make_header(key_id, &master_key, &iv);
    let ciphertext = aes256_ctr_apply(&enc_key, &iv, &plaintext, 0);
    assert_eq!(aes256_ctr_apply(&enc_key, &iv, &ciphertext, 0), plaintext);

    let mut rust_file = header.clone();
    rust_file.extend_from_slice(&ciphertext);

    let slice_offset = 23usize;
    let slice_len = 41usize;
    let expected_slice = &plaintext[slice_offset..slice_offset + slice_len];
    assert_eq!(
        aes256_ctr_apply(
            &enc_key,
            &iv,
            &ciphertext[slice_offset..slice_offset + slice_len],
            slice_offset as u64
        ),
        expected_slice
    );

    let mut live_prefix16 = Vec::new();
    live_prefix16.extend_from_slice(b"TGMBENC1");
    live_prefix16.push(1);
    live_prefix16.extend_from_slice(&[0, 0, 0]);
    live_prefix16.extend_from_slice(&key_id.to_le_bytes());

    p3fmt_observed(
        "P3FMT19",
        json!([
            "p3fmt",
            "mediabox_cipher_interop",
            key_id,
            hex_encode(&master_key),
            hex_encode(&header),
            hex_encode(&plaintext),
            hex_encode(&rust_file),
            slice_offset,
            slice_len
        ]),
        json!([
            hex_encode(&ciphertext),
            true,
            plaintext.len(),
            hex_encode(&plaintext),
            hex_encode(expected_slice),
            hex_encode(&live_prefix16),
            true,
            true,
            true
        ]),
        |reads| {
            assert_eq!(reads.len(), 10);
            assert_eq!(reads[8], true, "apply to fixture plaintext");
            assert_eq!(reads[9], true, "write live fixture");
            let live_header = hex_decode(reads[5].as_str().unwrap());
            json!([
                reads[0],
                reads[1],
                reads[2],
                reads[3],
                reads[4],
                hex_encode(&live_header[..16]),
                live_header.len() >= 64 && live_header[24] & 0x80 == 0,
                reads[6] == 64 + plaintext.len(),
                reads[7] == hex_encode(&plaintext)
            ])
        },
    );
}

#[test]
fn p3fmt_mediabox_file_cipher_tamper_detection_and_markers() {
    let key_id: u32 = 0x5566_7788;
    let mut master_key = [0u8; 32];
    for (i, b) in master_key.iter_mut().enumerate() {
        *b = (i as u8).wrapping_mul(9).wrapping_add(1);
    }
    let iv: [u8; 16] = [
        0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
        0x18,
    ];
    let plaintext = b"tamper-detection-payload-check-0123456789";
    let (header, enc_key) = mediabox_make_header(key_id, &master_key, &iv);
    let mut rust_file = header;
    rust_file.extend_from_slice(&aes256_ctr_apply(&enc_key, &iv, plaintext, 0));

    let watermark: i64 = 1_700_123_456_789;
    let expected_mig = mediabox_make_marker(b"TGMBMIG1", key_id, &master_key, watermark);
    let expected_unr = mediabox_make_marker(b"TGMBUNR1", key_id, &master_key, watermark);

    p3fmt_observed(
        "P3FMT20",
        json!([
            "p3fmt",
            "mediabox_cipher_tamper_and_markers",
            key_id,
            hex_encode(&master_key),
            hex_encode(&rust_file),
            watermark
        ]),
        json!([
            [true, true, true, true, true, true, true, true, true],
            1,
            hex_encode(&expected_mig),
            hex_encode(&expected_unr),
            true,
            true,
            true,
            true,
            true,
            true
        ]),
        |reads| {
            assert_eq!(reads.len(), 10);
            let header = reads[0].as_array().unwrap();
            let rejected: Vec<bool> = header
                .iter()
                .map(|trial| {
                    assert_eq!(trial.as_array().unwrap().len(), 2);
                    trial[0] == false
                        && (trial[1] == json!(["unavailable"])
                            || trial[1] == json!(["reader", false]))
                })
                .collect();
            let payload = reads[1].as_array().unwrap();
            assert_eq!(payload.len(), 2);
            let delta = match (payload[0].as_u64(), payload[1].as_u64()) {
                (Some(before), Some(after)) => {
                    i32::from(u8::try_from(before).unwrap() ^ u8::try_from(after).unwrap())
                }
                _ => -1,
            };
            json!([
                rejected,
                delta,
                reads[2],
                reads[3],
                reads[4] == watermark,
                reads[5].is_null(),
                reads[6].is_null(),
                reads[7] == watermark,
                reads[8].is_null(),
                reads[9].is_null()
            ])
        },
    );
}

#[test]
fn p3fmt_mediabox_filemap_v2_v1_crc_and_reopen() {
    let expected_map1 = encode_filemap_v2(Some(4096), &[(0, 100), (200, 150), (1000, 1048)]);
    assert_eq!(
        decode_filemap_v2(&expected_map1),
        (Some(4096), vec![(0, 100), (200, 150), (1000, 1048)])
    );
    let expected_map_nil = encode_filemap_v2(None, &[(16, 48)]);
    assert_eq!(decode_filemap_v2(&expected_map_nil), (None, vec![(16, 48)]));

    let rust_v2 = encode_filemap_v2(Some(8192), &[(10, 40), (100, 50)]);
    let rust_v1 = encode_filemap_v1(Some(2048), &[(0, 64), (128, 32)]);
    let mut tampered = rust_v2.clone();
    tampered[12] ^= 0x01;

    p3fmt_case(
        "P3FMT21",
        json!([
            "p3fmt",
            "mediabox_filemap_formats",
            hex_encode(&rust_v2),
            hex_encode(&rust_v1),
            hex_encode(&tampered)
        ]),
        json!([
            hex_encode(&expected_map1),
            1298,
            4096,
            [[0, 100], [200, 350], [1000, 2048]],
            hex_encode(&expected_map_nil),
            90,
            8192,
            [[10, 50], [100, 150]],
            96,
            2048,
            [[0, 64], [128, 160]],
            true
        ]),
    );
}

#[test]
fn p3fmt_storagebox_sqlite_schema_and_binary_rows() {
    let p1 = peer_id_i64(0, 3001);
    let p2 = peer_id_i64(2, 3002);
    let id_a = b"res_alpha";
    let id_b = b"res_beta";
    let md5_a = md5_digest(id_a);
    let md5_b = md5_digest(id_b);

    let encode_item_info = |id: &[u8], content_type: u8, size: i64| -> String {
        let mut v = Vec::new();
        v.push(0u8);
        v.extend_from_slice(&(id.len() as u16).to_le_bytes());
        v.extend_from_slice(id);
        v.push(content_type);
        v.extend_from_slice(&size.to_le_bytes());
        hex_encode(&v)
    };

    let mut t15_rows = [
        (hex_encode(&md5_a), encode_item_info(id_a, 1, 1024)),
        (hex_encode(&md5_b), encode_item_info(id_b, 2, 4096)),
    ];
    t15_rows.sort_by(|a, b| a.0.cmp(&b.0));

    let mut t16_rows = [
        (
            VbKey::new().bytes(&md5_a).i64_be(p1).u8(0).i32_be(10).hex(),
            String::new(),
        ),
        (
            VbKey::new().bytes(&md5_a).i64_be(p2).u8(0).i32_be(20).hex(),
            String::new(),
        ),
        (
            VbKey::new().bytes(&md5_b).i64_be(p1).u8(0).i32_be(11).hex(),
            String::new(),
        ),
    ];
    t16_rows.sort_by(|a, b| a.0.cmp(&b.0));

    let mut t17_rows = [
        (VbKey::new().i64_be(p1).bytes(&md5_a).hex(), String::new()),
        (VbKey::new().i64_be(p1).bytes(&md5_b).hex(), String::new()),
        (VbKey::new().i64_be(p2).bytes(&md5_a).hex(), String::new()),
    ];
    t17_rows.sort_by(|a, b| a.0.cmp(&b.0));

    let mut t19_rows = [
        (
            VbKey::new().i64_be(p1).u8(1).hex(),
            hex_encode(&1024i64.to_le_bytes()),
        ),
        (
            VbKey::new().i64_be(p1).u8(2).hex(),
            hex_encode(&4096i64.to_le_bytes()),
        ),
        (
            VbKey::new().i64_be(p2).u8(1).hex(),
            hex_encode(&1024i64.to_le_bytes()),
        ),
    ];
    t19_rows.sort_by(|a, b| a.0.cmp(&b.0));

    let t20_rows = [
        ("01".to_string(), hex_encode(&1024i64.to_le_bytes())),
        ("02".to_string(), hex_encode(&4096i64.to_le_bytes())),
    ];

    let t21_val = hex_encode(br#"{"version":2}"#);

    p3fmt_case(
        "P3FMT22",
        json!(["p3fmt", "storagebox_schema_and_rows"]),
        json!([{
            "t15": {
                "sql": "CREATE TABLE t15 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": t15_rows.iter().map(|(k, v)| json!([k, v])).collect::<Vec<_>>()
            },
            "t16": {
                "sql": "CREATE TABLE t16 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": t16_rows.iter().map(|(k, v)| json!([k, v])).collect::<Vec<_>>()
            },
            "t17": {
                "sql": "CREATE TABLE t17 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": t17_rows.iter().map(|(k, v)| json!([k, v])).collect::<Vec<_>>()
            },
            "t19": {
                "sql": "CREATE TABLE t19 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": t19_rows.iter().map(|(k, v)| json!([k, v])).collect::<Vec<_>>()
            },
            "t20": {
                "sql": "CREATE TABLE t20 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": t20_rows.iter().map(|(k, v)| json!([k, v])).collect::<Vec<_>>()
            },
            "t21": {
                "sql": "CREATE TABLE t21 (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID",
                "rows": [["0000", t21_val]]
            }
        }]),
    );
}
