use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;
type Num = [u32; 64];

const PRIME: &str = "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d22530f4dbfa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f642477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a695811051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b";
const VERIFIER: &str = "2588db70c573b13eb4601cbfb7aa4c1442bbf5aa49600c183f1cbc32a1aeaa03a4e2d84b2af2a424223433c4ff9f58c5a512e209c120a8659298ef5aa697baf1b4cf760c886c206c771b63f8cea70b0fa4b2293c0c4cc74160be8b304275bf56df97846d96d5862a08b5b6b4ff20fd425399de0916e32dd1d7d081554c8f0831f8bc8a7882551b005aab48f5b8bb44d62e640e363ab91dcc2c354046c787b736b81d4a403c102cf0704ae7d0c32b70621a78fc775472919a52e05c572714dad765506da55c3042618e65fe6c8000a060733162ba6c14e3124eef3a2ce16df902c7fffac040f5b2a010089188f9870d7d5c58bfe1606232cd9b4c91494791deee";
const SERVER: &str = "61ee2df340f38320cab1847bd9aa5090491438fda628ccc02e132dbfe3017672d507b6471190a3ac7117187ec62cc36138b60b37cc6ba5cd4485cd4926c97e8ba1f958c04a00343f0295075d2396fe18bbbec98e59b7e95c34aff2dc340a197752baf77a2ce0a61ecacae258ff58f9c4893d4e6dd1afbc49db1138781f20da0adabffee6f7ba86940de6d015a4d4c55ddbb1259408ab855ff36f19c1b92ca8a54a39cd9fef6d0c496ed0b04c9b013c9182393a65248365fc2d429445db45d2628fafeb572eb4f6724715296e3f84becb9c9f7cc9d95bdc4ed38abf96b91c41132a928f790ffa23cf994b02830c7437d30af9d428c5205db6ebf8a5bd206bb062";
const PASSWORD: &str = "fixture-password";
const GET: &str = "account.getPassword";
const SETTINGS: &str = "account.getPasswordSettings";
const UPDATE: &str = "account.updatePasswordSettings";
const TOKEN: &str = "account.getTmpPassword";
const DELETE: &str = "account.deleteAccount";
const CHECK: &str = "auth.checkPassword";
const RECOVER: &str = "auth.recoverPassword";
const METHODS: [&str; 7] = [GET, SETTINGS, UPDATE, TOKEN, DELETE, CHECK, RECOVER];
const YES: u32 = 0x997275b5;
const SESSION: i64 = 5150;
const SECRET_ID: i64 = 1457169811911372200;
const PBKDF_SECRET: &str = "33241adb5819d8a6676f0378b43e37566417af711817a9bd0cb8733f2ed6a3a0";
const SHA_SECRET: &str = "431815ab0d69b6aadaba10d68baa4bc4e8a37fd02ca8d54a2e9ae36c77340787";
const BAD_SUM_SECRET: &str = "33241adb5819d8a6676f0378b43e37569c97480651f1fac30dbce6fce955848e";
const BAD_SUM_ID: i64 = 3997548254709162414;

fn hex(value: &str) -> Bytes {
    (0..value.len() / 2)
        .map(|index| u8::from_str_radix(&value[index * 2..index * 2 + 2], 16).unwrap())
        .collect()
}

fn secret() -> Bytes {
    (1u8..=31).chain([0xfd]).collect()
}

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Bytes {
    let mut data = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        let size = (value.len() as u32).to_le_bytes();
        vec![254, size[0], size[1], size[2]]
    };
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn algorithm(salt1: &[u8], salt2: &[u8], g: u32) -> Bytes {
    join(&[
        words(&[0x3a912d4a]),
        blob(salt1),
        blob(salt2),
        words(&[g]),
        blob(&hex(PRIME)),
    ])
}

fn current() -> Bytes {
    algorithm(&[1; 8], &[2; 8], 3)
}

fn next() -> Bytes {
    algorithm(&[5; 8], &[6; 8], 3)
}

fn unknown() -> Bytes {
    words(&[0xd45ab096])
}

fn secure_next() -> Bytes {
    join(&[words(&[0xbbf2dda0]), blob(&[3; 8])])
}

struct State {
    flags: u32,
    current: Option<Bytes>,
    hint: Option<&'static str>,
    pattern: Option<&'static str>,
    next: Bytes,
    secure: Bytes,
    reset: Option<u32>,
}

impl State {
    fn none() -> State {
        State {
            flags: 0,
            current: None,
            hint: None,
            pattern: None,
            next: next(),
            secure: secure_next(),
            reset: None,
        }
    }

    fn set() -> State {
        State {
            current: Some(current()),
            ..State::none()
        }
    }

    fn bytes(&self) -> Bytes {
        let mut flags = self.flags;
        let mut middle = vec![];
        if let Some(algorithm) = &self.current {
            flags |= 4;
            middle.extend(algorithm);
            middle.extend(blob(&hex(SERVER)));
            middle.extend(long(SESSION));
        }
        if let Some(hint) = self.hint {
            flags |= 8;
            middle.extend(text(hint));
        }
        if let Some(pattern) = self.pattern {
            flags |= 16;
            middle.extend(text(pattern));
        }
        let mut data = join(&[words(&[0x957b50fb, 0]), middle, self.next.clone()]);
        data.extend(&self.secure);
        data.extend(blob(&[4; 16]));
        if let Some(reset) = self.reset {
            flags |= 32;
            data.extend(words(&[reset]));
        }
        data[4..8].copy_from_slice(&flags.to_le_bytes());
        data
    }
}

fn secure_settings(kind: &str, encrypted: &[u8], id: i64) -> Bytes {
    let algorithm = match kind {
        "pbkdf2" => join(&[words(&[0xbbf2dda0]), blob(&[4; 8])]),
        "sha512" => join(&[words(&[0x86471d92]), blob(&[7; 8])]),
        _ => words(&[0x004a8537]),
    };
    join(&[words(&[0x1527bcac]), algorithm, blob(encrypted), long(id)])
}

fn settings(email: Option<&str>, secure: Option<Bytes>) -> Bytes {
    let flags = u32::from(email.is_some()) | if secure.is_some() { 2 } else { 0 };
    join(&[
        words(&[0x9a5c33e5, flags]),
        email.map(text).unwrap_or_default(),
        secure.unwrap_or_default(),
    ])
}

fn stored() -> Bytes {
    settings(
        Some("fixture@example.org"),
        Some(secure_settings("pbkdf2", &hex(PBKDF_SECRET), SECRET_ID)),
    )
}

fn authorized(peer: i64, phone: &str) -> Bytes {
    join(&[
        words(&[0x2ea2c0d4, 4]),
        vec![1, 7, 0, 0],
        words(&[0xb1b8cc83, 0x410, 0]),
        long(peer),
        text(phone),
    ])
}

fn sign_up_required() -> Bytes {
    words(&[0x44747e9a, 0])
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> &'a [u8] {
        let (head, tail) = self.0.split_at(count);
        self.0 = tail;
        head
    }

    fn word(&mut self) -> u32 {
        u32::from_le_bytes(self.take(4).try_into().unwrap())
    }

    fn long(&mut self) -> i64 {
        i64::from_le_bytes(self.take(8).try_into().unwrap())
    }

    fn blob(&mut self) -> &'a [u8] {
        let first = self.take(1)[0];
        let (length, header) = if first == 254 {
            let size = self.take(3);
            (
                u32::from_le_bytes([size[0], size[1], size[2], 0]) as usize,
                4,
            )
        } else {
            (first as usize, 1)
        };
        let value = self.take(length);
        self.take((4 - (header + length) % 4) % 4);
        value
    }

    fn expect(&mut self, value: &[u8]) {
        assert_eq!(self.take(value.len()), value);
    }

    fn end(&self) {
        assert_eq!(self.0, &[] as &[u8]);
    }

    fn proof(&mut self) {
        assert_eq!(self.word(), 0xd27ff082);
        assert_eq!(self.long(), SESSION);
        let public = self.blob();
        let proof = self.blob();
        assert_eq!(public.len(), 256);
        assert_eq!(proof, expected_proof(public));
    }
}

fn greater_or_equal(a: &Num, b: &Num) -> bool {
    a.iter().rev().cmp(b.iter().rev()) != std::cmp::Ordering::Less
}

fn subtract(a: &mut Num, b: &Num) {
    let mut borrow = 0i64;
    for index in 0..64 {
        let value = i64::from(a[index]) - i64::from(b[index]) - borrow;
        a[index] = value as u32;
        borrow = i64::from(value < 0);
    }
}

fn number(value: &[u8]) -> Num {
    let mut result = [0; 64];
    for (index, byte) in value.iter().rev().enumerate() {
        result[index / 4] |= u32::from(*byte) << (8 * (index % 4));
    }
    result
}

fn number_bytes(value: &Num) -> Bytes {
    value.iter().rev().flat_map(|x| x.to_be_bytes()).collect()
}

struct Field {
    p: Num,
    inverse: u32,
    radix: Num,
}

impl Field {
    fn new() -> Field {
        let p = number(&hex(PRIME));
        let mut inverse = 1u32;
        for _ in 0..5 {
            inverse = inverse.wrapping_mul(2u32.wrapping_sub(p[0].wrapping_mul(inverse)));
        }
        let mut radix = [0; 64];
        radix[0] = 1;
        for _ in 0..4096 {
            let mut carry = 0;
            for limb in radix.iter_mut() {
                let top = *limb >> 31;
                *limb = (*limb << 1) | carry;
                carry = top;
            }
            if carry != 0 || greater_or_equal(&radix, &p) {
                subtract(&mut radix, &p);
            }
        }
        Field {
            p,
            inverse: 0u32.wrapping_sub(inverse),
            radix,
        }
    }

    fn montgomery(&self, a: &Num, b: &Num) -> Num {
        let mut t = [0u64; 66];
        for factor in b.iter().map(|x| u64::from(*x)) {
            let mut carry = 0;
            for j in 0..64 {
                let sum = t[j] + u64::from(a[j]) * factor + carry;
                t[j] = sum & 0xffff_ffff;
                carry = sum >> 32;
            }
            let sum = t[64] + carry;
            t[64] = sum & 0xffff_ffff;
            t[65] = sum >> 32;
            let m = u64::from((t[0] as u32).wrapping_mul(self.inverse));
            let mut carry = (t[0] + m * u64::from(self.p[0])) >> 32;
            for j in 1..64 {
                let sum = t[j] + m * u64::from(self.p[j]) + carry;
                t[j - 1] = sum & 0xffff_ffff;
                carry = sum >> 32;
            }
            let sum = t[64] + carry;
            t[63] = sum & 0xffff_ffff;
            t[64] = t[65] + (sum >> 32);
        }
        let mut result = [0; 64];
        for j in 0..64 {
            result[j] = t[j] as u32;
        }
        if t[64] != 0 || greater_or_equal(&result, &self.p) {
            subtract(&mut result, &self.p);
        }
        result
    }

    fn multiply(&self, a: &Num, b: &Num) -> Num {
        self.montgomery(&self.montgomery(a, b), &self.radix)
    }

    fn power(&self, base: &Num, exponent: &[u8]) -> Num {
        let mut one = [0; 64];
        one[0] = 1;
        let base = self.montgomery(base, &self.radix);
        let mut result = self.montgomery(&one, &self.radix);
        for byte in exponent {
            for bit in (0..8).rev() {
                result = self.montgomery(&result, &result);
                if (byte >> bit) & 1 != 0 {
                    result = self.montgomery(&result, &base);
                }
            }
        }
        self.montgomery(&result, &one)
    }
}

fn sha256(parts: &[&[u8]]) -> Bytes {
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
    let mut data = parts.concat();
    let bits = data.len() as u64 * 8;
    data.push(0x80);
    data.resize(data.len().div_ceil(64) * 64, 0);
    if data[data.len() - 8..].iter().any(|x| *x != 0) || (bits / 8) % 64 >= 56 {
        data.resize(data.len() + 64, 0);
    }
    let end = data.len();
    data[end - 8..].copy_from_slice(&bits.to_be_bytes());
    let mut h: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
        0x5be0cd19,
    ];
    for block in data.chunks(64) {
        let mut w = [0u32; 64];
        for i in 0..16 {
            w[i] = u32::from_be_bytes(block[i * 4..i * 4 + 4].try_into().unwrap());
        }
        for i in 16..64 {
            let a = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let b = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16]
                .wrapping_add(a)
                .wrapping_add(w[i - 7])
                .wrapping_add(b);
        }
        let mut v = h;
        for i in 0..64 {
            let e = v[4];
            let a = v[0];
            let t1 = v[7]
                .wrapping_add(e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25))
                .wrapping_add((e & v[5]) ^ (!e & v[6]))
                .wrapping_add(K[i])
                .wrapping_add(w[i]);
            let t2 = (a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22))
                .wrapping_add((a & v[1]) ^ (a & v[2]) ^ (v[1] & v[2]));
            v.rotate_right(1);
            v[0] = t1.wrapping_add(t2);
            v[4] = v[4].wrapping_add(t1);
        }
        for i in 0..8 {
            h[i] = h[i].wrapping_add(v[i]);
        }
    }
    h.iter().flat_map(|x| x.to_be_bytes()).collect()
}

const WIDE: [u64; 80] = [
    0x428a2f98d728ae22,
    0x7137449123ef65cd,
    0xb5c0fbcfec4d3b2f,
    0xe9b5dba58189dbbc,
    0x3956c25bf348b538,
    0x59f111f1b605d019,
    0x923f82a4af194f9b,
    0xab1c5ed5da6d8118,
    0xd807aa98a3030242,
    0x12835b0145706fbe,
    0x243185be4ee4b28c,
    0x550c7dc3d5ffb4e2,
    0x72be5d74f27b896f,
    0x80deb1fe3b1696b1,
    0x9bdc06a725c71235,
    0xc19bf174cf692694,
    0xe49b69c19ef14ad2,
    0xefbe4786384f25e3,
    0x0fc19dc68b8cd5b5,
    0x240ca1cc77ac9c65,
    0x2de92c6f592b0275,
    0x4a7484aa6ea6e483,
    0x5cb0a9dcbd41fbd4,
    0x76f988da831153b5,
    0x983e5152ee66dfab,
    0xa831c66d2db43210,
    0xb00327c898fb213f,
    0xbf597fc7beef0ee4,
    0xc6e00bf33da88fc2,
    0xd5a79147930aa725,
    0x06ca6351e003826f,
    0x142929670a0e6e70,
    0x27b70a8546d22ffc,
    0x2e1b21385c26c926,
    0x4d2c6dfc5ac42aed,
    0x53380d139d95b3df,
    0x650a73548baf63de,
    0x766a0abb3c77b2a8,
    0x81c2c92e47edaee6,
    0x92722c851482353b,
    0xa2bfe8a14cf10364,
    0xa81a664bbc423001,
    0xc24b8b70d0f89791,
    0xc76c51a30654be30,
    0xd192e819d6ef5218,
    0xd69906245565a910,
    0xf40e35855771202a,
    0x106aa07032bbd1b8,
    0x19a4c116b8d2d0c8,
    0x1e376c085141ab53,
    0x2748774cdf8eeb99,
    0x34b0bcb5e19b48a8,
    0x391c0cb3c5c95a63,
    0x4ed8aa4ae3418acb,
    0x5b9cca4f7763e373,
    0x682e6ff3d6b2b8a3,
    0x748f82ee5defb2fc,
    0x78a5636f43172f60,
    0x84c87814a1f0ab72,
    0x8cc702081a6439ec,
    0x90befffa23631e28,
    0xa4506cebde82bde9,
    0xbef9a3f7b2c67915,
    0xc67178f2e372532b,
    0xca273eceea26619c,
    0xd186b8c721c0c207,
    0xeada7dd6cde0eb1e,
    0xf57d4f7fee6ed178,
    0x06f067aa72176fba,
    0x0a637dc5a2c898a6,
    0x113f9804bef90dae,
    0x1b710b35131c471b,
    0x28db77f523047d84,
    0x32caab7b40c72493,
    0x3c9ebe0a15c9bebc,
    0x431d67c49c100d4c,
    0x4cc5d4becb3e42b6,
    0x597f299cfc657e2a,
    0x5fcb6fab3ad6faec,
    0x6c44198c4a475817,
];

const WIDE_START: [u64; 8] = [
    0x6a09e667f3bcc908,
    0xbb67ae8584caa73b,
    0x3c6ef372fe94f82b,
    0xa54ff53a5f1d36f1,
    0x510e527fade682d1,
    0x9b05688c2b3e6c1f,
    0x1f83d9abfb41bd6b,
    0x5be0cd19137e2179,
];

fn compress(state: &mut [u64; 8], block: &[u8]) {
    let mut w = [0u64; 80];
    for i in 0..16 {
        w[i] = u64::from_be_bytes(block[i * 8..i * 8 + 8].try_into().unwrap());
    }
    for i in 16..80 {
        let a = w[i - 15].rotate_right(1) ^ w[i - 15].rotate_right(8) ^ (w[i - 15] >> 7);
        let b = w[i - 2].rotate_right(19) ^ w[i - 2].rotate_right(61) ^ (w[i - 2] >> 6);
        w[i] = w[i - 16]
            .wrapping_add(a)
            .wrapping_add(w[i - 7])
            .wrapping_add(b);
    }
    let mut v = *state;
    for i in 0..80 {
        let e = v[4];
        let a = v[0];
        let t1 = v[7]
            .wrapping_add(e.rotate_right(14) ^ e.rotate_right(18) ^ e.rotate_right(41))
            .wrapping_add((e & v[5]) ^ (!e & v[6]))
            .wrapping_add(WIDE[i])
            .wrapping_add(w[i]);
        let t2 = (a.rotate_right(28) ^ a.rotate_right(34) ^ a.rotate_right(39))
            .wrapping_add((a & v[1]) ^ (a & v[2]) ^ (v[1] & v[2]));
        v.rotate_right(1);
        v[0] = t1.wrapping_add(t2);
        v[4] = v[4].wrapping_add(t1);
    }
    for i in 0..8 {
        state[i] = state[i].wrapping_add(v[i]);
    }
}

fn finish(mut state: [u64; 8], consumed: usize, tail: &[u8]) -> Bytes {
    let bits = (consumed + tail.len()) as u128 * 8;
    let mut data = tail.to_vec();
    data.push(0x80);
    while data.len() % 128 != 112 {
        data.push(0);
    }
    data.extend(bits.to_be_bytes());
    for block in data.chunks(128) {
        compress(&mut state, block);
    }
    state.iter().flat_map(|x| x.to_be_bytes()).collect()
}

fn pbkdf2(password: &[u8], salt: &[u8]) -> Bytes {
    let pads = [0x36u8, 0x5c].map(|byte| {
        let mut block = [byte; 128];
        for (target, source) in block.iter_mut().zip(password) {
            *target ^= source;
        }
        let mut state = WIDE_START;
        compress(&mut state, &block);
        state
    });
    let mac = |message: &[u8]| finish(pads[1], 128, &finish(pads[0], 128, message));
    let mut block = mac(&[salt, &1u32.to_be_bytes()].concat());
    let mut result = block.clone();
    for _ in 1..100_000 {
        block = mac(&block);
        for (target, source) in result.iter_mut().zip(&block) {
            *target ^= source;
        }
    }
    result
}

fn expected_proof(public: &[u8]) -> Bytes {
    let field = Field::new();
    let server = hex(SERVER);
    let scramble = sha256(&[public, &server]);
    let shared = field.power(
        &field.multiply(
            &number(public),
            &field.power(&number(&hex(VERIFIER)), &scramble),
        ),
        &1280u32.to_be_bytes(),
    );
    let key = sha256(&[&number_bytes(&shared)]);
    let group: Bytes = sha256(&[&hex(PRIME)])
        .iter()
        .zip(sha256(&[&number_bytes(&number(&[3]))]))
        .map(|(a, b)| a ^ b)
        .collect();
    sha256(&[
        &group,
        &sha256(&[&[1; 8]]),
        &sha256(&[&[2; 8]]),
        public,
        &server,
        &key,
    ])
}

fn check_new_password(reader: &mut Reader, password: &str) {
    assert_eq!(reader.word(), 0x3a912d4a);
    let salt = reader.blob();
    assert_eq!(salt.len(), 40);
    assert_eq!(salt[..8], [5; 8]);
    assert_eq!(reader.blob(), [6; 8]);
    assert_eq!(reader.word(), 3);
    assert_eq!(reader.blob(), hex(PRIME));
    let hash = reader.blob();
    let inner = sha256(&[
        &[6; 8],
        &sha256(&[salt, password.as_bytes(), salt]),
        &[6; 8],
    ]);
    let exponent = sha256(&[&[6; 8], &pbkdf2(&inner, salt), &[6; 8]]);
    assert_eq!(
        number(hash),
        Field::new().power(&number(&[3]), &exponent),
        "new password verifier"
    );
}

fn observe(cases: Vec<(Vec<Value>, Value)>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs: Vec<_> = cases
        .into_iter()
        .map(|(actions, replies)| json!({"actions":actions,"replies":replies,"methods":METHODS}))
        .collect();
    batch("linked-twostep_srp", &inputs)
}

fn requests(output: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(output["requests"][method].clone()).unwrap()
}

fn counts(output: &Value) -> [usize; 7] {
    METHODS.map(|method| requests(output, method).len())
}

fn done() -> Value {
    json!(["done"])
}

fn gave(value: Value) -> Value {
    json!([value, "done"])
}

fn failed(value: &str) -> Value {
    json!([["error", value]])
}

fn get_request() -> Bytes {
    words(&[0x548a30f5])
}

fn settings_request(data: &[u8]) {
    let mut reader = Reader(data);
    assert_eq!(reader.word(), 0x9cd4eaf9);
    reader.proof();
    reader.end();
}

fn password_case(value: &str) -> Value {
    json!(["authPassword", value, true])
}

#[test]
fn configuration_reports_pending_email_hint_and_reset_date() {
    let replies = [
        State::none(),
        State {
            pattern: Some("a***@example.org"),
            ..State::none()
        },
        State {
            flags: 3,
            hint: Some("city"),
            pattern: Some("b***@example.org"),
            reset: Some(1_900_000_000),
            ..State::set()
        },
        State::set(),
    ]
    .map(|state| state.bytes());
    let output = observe(vec![(vec![json!(["config"]); 4], json!({(GET):replies}))]);
    assert_eq!(
        output[0]["trace"],
        json!([
            gave(json!(["notSet", null])),
            gave(json!(["notSet", ["a***@example.org", null]])),
            gave(json!([
                "set",
                "city",
                true,
                ["b***@example.org", null],
                true,
                1_900_000_000
            ])),
            gave(json!(["set", "", false, null, false, null])),
        ])
    );
    assert_eq!(requests(&output[0], GET), vec![get_request(); 4]);
}

#[test]
fn settings_request_proves_the_password_and_parses_the_secret() {
    let success = |reply: Bytes| {
        (
            vec![json!(["settings", PASSWORD])],
            json!({(GET):[State::set().bytes()],(SETTINGS):[reply]}),
        )
    };
    let failure = |get: Value, settings: Value| {
        (
            vec![json!(["settings", PASSWORD])],
            json!({(GET):[get],(SETTINGS):[settings]}),
        )
    };
    let set = json!(State::set().bytes());
    let mut cases = vec![
        success(stored()),
        success(settings(None, None)),
        success(settings(
            None,
            Some(secure_settings("sha512", &hex(SHA_SECRET), 9)),
        )),
        success(settings(
            None,
            Some(secure_settings("unknown", &[8; 32], -1)),
        )),
        success(settings(None, Some(secure_settings("pbkdf2", &[8; 31], 9)))),
    ];
    for error in ["PASSWORD_HASH_INVALID", "FLOOD_WAIT_3", "OTHER"] {
        cases.push(failure(set.clone(), json!(error)));
    }
    for error in ["PASSWORD_HASH_INVALID", "FLOOD_WAIT_3", "OTHER"] {
        cases.push(failure(json!(error), json!("UNUSED")));
    }
    cases.push(failure(json!(State::none().bytes()), json!("UNUSED")));
    let weak = State {
        current: Some(algorithm(&[1; 8], &[2; 8], 1)),
        ..State::none()
    };
    cases.push(failure(json!(weak.bytes()), json!("UNUSED")));
    let output = observe(cases);
    let results: Vec<_> = output.iter().map(|o| o["trace"][0].clone()).collect();
    assert_eq!(
        results,
        vec![
            gave(json!([
                "fixture@example.org",
                [hex(PBKDF_SECRET), ["pbkdf2", vec![4; 8], 100000], SECRET_ID]
            ])),
            gave(json!(["", null])),
            gave(json!(["", [hex(SHA_SECRET), ["sha512", vec![7; 8]], 9]])),
            gave(json!(["", [vec![8; 32], ["unknown"], -1]])),
            failed("generic"),
            failed("invalidPassword"),
            failed("limitExceeded"),
            failed("generic"),
            failed("invalidPassword"),
            failed("limitExceeded"),
            failed("generic"),
            failed("generic"),
            failed("generic"),
        ]
    );
    for (index, o) in output.iter().enumerate() {
        assert_eq!(requests(o, GET), vec![get_request()]);
        let sent = requests(o, SETTINGS);
        assert_eq!(sent.len(), usize::from(index < 8), "case {index}");
        if index < 2 {
            settings_request(&sent[0]);
        }
    }
}

#[test]
fn secure_id_access_decrypts_the_stored_secret_or_rejects_the_password() {
    let case = |reply: Bytes| {
        (
            vec![json!(["access", PASSWORD])],
            json!({(GET):[State::set().bytes()],(SETTINGS):[reply]}),
        )
    };
    let with = |kind: &str, encrypted: &str, id: i64| {
        case(settings(
            None,
            Some(secure_settings(kind, &hex(encrypted), id)),
        ))
    };
    let output = observe(vec![
        case(stored()),
        with("sha512", SHA_SECRET, SECRET_ID),
        with("pbkdf2", PBKDF_SECRET, SECRET_ID + 1),
        with("pbkdf2", BAD_SUM_SECRET, BAD_SUM_ID),
        with("unknown", PBKDF_SECRET, SECRET_ID),
        (
            vec![json!(["access", PASSWORD])],
            json!({(GET):["PASSWORD_HASH_INVALID"]}),
        ),
    ]);
    let results: Vec<_> = output.iter().map(|o| o["trace"][0].clone()).collect();
    assert_eq!(
        results,
        vec![
            gave(json!([secret(), SECRET_ID, "fixture@example.org", true])),
            gave(json!([secret(), SECRET_ID, "", true])),
            failed("secretPasswordMismatch"),
            failed("secretPasswordMismatch"),
            failed("secretPasswordMismatch"),
            failed("passwordError(AuthorizationPasswordVerificationError.invalidPassword)"),
        ]
    );
    for o in &output[..5] {
        assert_eq!(counts(o), [1, 1, 0, 0, 0, 0, 0]);
    }
}

fn check_secret_update(request: &[u8], password: &str) -> (Bytes, Bytes, i64) {
    let mut reader = Reader(request);
    assert_eq!(reader.word(), 0xa59b102f);
    reader.proof();
    assert_eq!([reader.word(), reader.word()], [0xc23727c9, 4]);
    assert_eq!([reader.word(), reader.word()], [0x1527bcac, 0xbbf2dda0]);
    let salt = reader.blob().to_vec();
    assert_eq!(salt.len(), 40);
    assert_eq!(salt[..8], [3; 8]);
    let encrypted = reader.blob().to_vec();
    assert_eq!(encrypted.len(), 32, "{password}");
    let id = reader.long();
    reader.end();
    (salt, encrypted, id)
}

fn decrypt(password: &str, salt: &[u8], encrypted: &[u8], id: i64) -> Value {
    let output = observe(vec![(
        vec![json!(["decrypt", password, "pbkdf2", salt, encrypted, id])],
        json!({}),
    )]);
    output[0]["trace"][0].clone()
}

#[test]
fn secure_secret_update_encrypts_under_a_new_salt() {
    let case = |get: Value, update: Value| {
        (
            vec![json!(["secret", PASSWORD, secret()])],
            json!({(GET):[get],(UPDATE):[update]}),
        )
    };
    let set = json!(State::set().bytes());
    let unsupported = State {
        secure: words(&[0x004a8537]),
        ..State::set()
    };
    let weak = State {
        current: Some(unknown()),
        ..State::none()
    };
    let output = observe(vec![
        case(set.clone(), json!(words(&[YES]))),
        case(set, json!("OTHER")),
        case(json!("OTHER"), json!("UNUSED")),
        case(json!(State::none().bytes()), json!("UNUSED")),
        case(json!(unsupported.bytes()), json!("UNUSED")),
        case(json!(weak.bytes()), json!("UNUSED")),
    ]);
    let results: Vec<_> = output.iter().map(|o| o["trace"][0].clone()).collect();
    assert_eq!(
        results,
        vec![
            gave(json!("success")),
            failed("generic"),
            failed("generic"),
            failed("generic"),
            failed("generic"),
            failed("generic"),
        ]
    );
    for (index, o) in output.iter().enumerate() {
        assert_eq!(requests(o, UPDATE).len(), usize::from(index < 2));
    }
    let (salt, encrypted, id) = check_secret_update(&requests(&output[0], UPDATE)[0], PASSWORD);
    assert_eq!(id, SECRET_ID);
    assert_eq!(decrypt(PASSWORD, &salt, &encrypted, id), json!(secret()));
    assert_eq!(decrypt("wrong", &salt, &encrypted, id), Value::Null);
}

#[test]
fn secure_id_access_creates_and_uploads_a_secret_when_none_is_stored() {
    let case = |update: Value| {
        (
            vec![json!(["access", PASSWORD])],
            json!({(GET):[State::set().bytes(),State::set().bytes()],(SETTINGS):[settings(None,None)],(UPDATE):[update]}),
        )
    };
    let output = observe(vec![case(json!(words(&[YES]))), case(json!("OTHER"))]);
    assert_eq!(output[1]["trace"][0], failed("generic"));
    assert_eq!(counts(&output[0]), [2, 1, 1, 0, 0, 0, 0]);
    let result = &output[0]["trace"][0][0];
    let created: Bytes = serde_json::from_value(result[0].clone()).unwrap();
    assert_eq!(created.len(), 32);
    assert_eq!(
        created.iter().map(|x| u32::from(*x)).sum::<u32>() % 255,
        239
    );
    let id = i64::from_le_bytes(sha256(&[&created])[..8].try_into().unwrap());
    assert_eq!(output[0]["trace"][0], gave(json!([created, id, "", false])));
    let (salt, encrypted, sent) = check_secret_update(&requests(&output[0], UPDATE)[0], PASSWORD);
    assert_eq!(sent, id);
    assert_eq!(decrypt(PASSWORD, &salt, &encrypted, id), json!(created));
}

fn update(current: Value, new: Value) -> Value {
    json!(["update", current, new])
}

#[test]
fn first_password_is_set_with_hint_and_email_and_reports_the_unconfirmed_pattern() {
    let pattern = State {
        pattern: Some("p***@example.org"),
        ..State::set()
    };
    let case = |reply: Value, third: Bytes| {
        (
            vec![update(
                Value::Null,
                json!([PASSWORD, "the hint", "me@example.org"]),
            )],
            json!({(GET):[State::none().bytes(),State::none().bytes(),third],(UPDATE):[reply]}),
        )
    };
    let empty = State::none().bytes();
    let output = observe(vec![
        case(json!(words(&[YES])), empty.clone()),
        case(json!("EMAIL_UNCONFIRMED_6"), pattern.bytes()),
        case(json!("EMAIL_UNCONFIRMED"), pattern.bytes()),
        case(json!("EMAIL_UNCONFIRMED_x"), pattern.bytes()),
        case(json!("EMAIL_UNCONFIRMED_6"), empty.clone()),
        case(json!("EMAIL_INVALID"), empty.clone()),
        case(json!("OTHER"), empty),
    ]);
    let results: Vec<_> = output.iter().map(|o| o["trace"][0].clone()).collect();
    assert_eq!(
        results,
        vec![
            gave(json!([PASSWORD, null])),
            gave(json!([PASSWORD, ["p***@example.org", 6]])),
            gave(json!([PASSWORD, ["p***@example.org", null]])),
            gave(json!([PASSWORD, ["p***@example.org", null]])),
            gave(json!([PASSWORD, null])),
            failed("invalidEmail"),
            failed("generic"),
        ]
    );
    let reads: Vec<_> = output.iter().map(|o| requests(o, GET).len()).collect();
    assert_eq!(reads, [2, 3, 3, 3, 3, 2, 2]);
    let sent = requests(&output[0], UPDATE).remove(0);
    let mut reader = Reader(&sent);
    assert_eq!(
        [reader.word(), reader.word(), reader.word(), reader.word()],
        [0xa59b102f, 0x9880f658, 0xc23727c9, 3]
    );
    check_new_password(&mut reader, PASSWORD);
    reader.expect(&join(&[text("the hint"), text("me@example.org")]));
    reader.end();
}

#[test]
fn removing_a_password_sends_the_unknown_algorithm() {
    let output = observe(vec![
        (
            vec![update(json!(PASSWORD), Value::Null)],
            json!({(GET):[State::set().bytes(),State::set().bytes(),State::set().bytes()],(SETTINGS):[settings(None,None)],(UPDATE):[words(&[YES])]}),
        ),
        (
            vec![update(Value::Null, Value::Null)],
            json!({(GET):[State::none().bytes(),State::none().bytes()],(UPDATE):[words(&[YES])]}),
        ),
        (
            vec![update(Value::Null, Value::Null)],
            json!({(GET):[State::none().bytes(),State::none().bytes()],(UPDATE):["OTHER"]}),
        ),
    ]);
    assert_eq!(output[0]["trace"][0], gave(json!("none")));
    assert_eq!(output[1]["trace"][0], gave(json!("none")));
    assert_eq!(output[2]["trace"][0], failed("generic"));
    assert_eq!(counts(&output[0]), [3, 1, 1, 0, 0, 0, 0]);
    assert_eq!(counts(&output[1]), [2, 0, 1, 0, 0, 0, 0]);
    let removal = join(&[
        words(&[0xc23727c9, 3, 0xd45ab096]),
        blob(&[]),
        text(""),
        text(""),
    ]);
    let sent = requests(&output[0], UPDATE).remove(0);
    let mut reader = Reader(&sent);
    assert_eq!(reader.word(), 0xa59b102f);
    reader.proof();
    reader.expect(&removal);
    reader.end();
    assert_eq!(
        requests(&output[1], UPDATE),
        vec![join(&[
            words(&[0xa59b102f, 0x9880f658, 0xc23727c9, 2]),
            text("")
        ])]
    );
}

#[test]
fn changing_a_password_re_encrypts_the_secure_secret() {
    let output = observe(vec![(
        vec![update(json!(PASSWORD), json!(["next password", "", null]))],
        json!({(GET):[State::set().bytes(),State::set().bytes(),State::set().bytes()],(SETTINGS):[stored()],(UPDATE):[words(&[YES])]}),
    )]);
    assert_eq!(output[0]["trace"][0], gave(json!(["next password", null])));
    let sent = requests(&output[0], UPDATE).remove(0);
    let mut reader = Reader(&sent);
    assert_eq!(reader.word(), 0xa59b102f);
    reader.proof();
    assert_eq!([reader.word(), reader.word()], [0xc23727c9, 5]);
    check_new_password(&mut reader, "next password");
    reader.expect(&text(""));
    assert_eq!([reader.word(), reader.word()], [0x1527bcac, 0xbbf2dda0]);
    let salt = reader.blob().to_vec();
    assert_eq!((salt.len(), &salt[..8]), (40, &[3u8; 8][..]));
    let encrypted = reader.blob().to_vec();
    assert_eq!(reader.long(), SECRET_ID);
    reader.end();
    assert_eq!(
        decrypt("next password", &salt, &encrypted, SECRET_ID),
        json!(secret())
    );
}

#[test]
fn password_update_fails_generically_at_every_step() {
    let weak = State {
        current: Some(algorithm(&[1; 8], &[2; 8], 1)),
        ..State::none()
    };
    let no_next = State {
        next: unknown(),
        ..State::none()
    };
    let no_secure = State {
        secure: words(&[0x004a8537]),
        ..State::set()
    };
    let mismatched = settings(None, Some(secure_settings("pbkdf2", &hex(PBKDF_SECRET), 9)));
    let case = |current: Value, gets: Vec<Value>, reply: Value| {
        (
            vec![update(current, json!(["next password", "h", null]))],
            json!({(GET):gets,(SETTINGS):[reply]}),
        )
    };
    let set = json!(State::set().bytes());
    let output = observe(vec![
        case(Value::Null, vec![json!("OTHER")], json!("UNUSED")),
        case(
            json!(PASSWORD),
            vec![set.clone(), set.clone()],
            json!("OTHER"),
        ),
        case(
            json!(PASSWORD),
            vec![set.clone(), set.clone(), json!("OTHER")],
            json!(stored()),
        ),
        case(
            json!(PASSWORD),
            vec![set.clone(), set.clone(), json!(weak.bytes())],
            json!(stored()),
        ),
        case(
            Value::Null,
            vec![json!(no_next.bytes()), json!(no_next.bytes())],
            json!("UNUSED"),
        ),
        case(
            json!(PASSWORD),
            vec![set.clone(), set.clone(), set.clone()],
            json!(mismatched),
        ),
        case(
            json!(PASSWORD),
            vec![set.clone(), set, json!(no_secure.bytes())],
            json!(stored()),
        ),
    ]);
    for (index, o) in output.iter().enumerate() {
        assert_eq!(o["trace"][0], failed("generic"), "case {index}");
        assert_eq!(requests(o, UPDATE), Vec::<Bytes>::new(), "case {index}");
    }
    let reads: Vec<_> = output.iter().map(|o| requests(o, GET).len()).collect();
    assert_eq!(reads, [1, 2, 3, 3, 2, 3, 3]);
}

#[test]
fn recovery_email_update_uses_the_current_password_and_maps_confirmation_states() {
    let pattern = State {
        pattern: Some("r***@example.org"),
        ..State::set()
    };
    let case = |first: Bytes, reply: Value| {
        (
            vec![json!(["email", PASSWORD, "new@example.org"])],
            json!({(GET):[first, pattern.bytes()],(UPDATE):[reply]}),
        )
    };
    let set = State::set().bytes();
    let none = State::none().bytes();
    let weak = State {
        current: Some(unknown()),
        ..State::none()
    };
    let output = observe(vec![
        case(set.clone(), json!(words(&[YES]))),
        case(none.clone(), json!("EMAIL_UNCONFIRMED_8")),
        case(none.clone(), json!("EMAIL_UNCONFIRMED_")),
        case(none.clone(), json!("EMAIL_INVALID")),
        case(none, json!("OTHER")),
        case(weak.bytes(), json!("UNUSED")),
        (
            vec![json!(["email", PASSWORD, "new@example.org"])],
            json!({(GET):["OTHER"]}),
        ),
    ]);
    let results: Vec<_> = output.iter().map(|o| o["trace"][0].clone()).collect();
    assert_eq!(
        results,
        vec![
            gave(json!([PASSWORD, null])),
            gave(json!([PASSWORD, ["r***@example.org", 8]])),
            gave(json!([PASSWORD, ["r***@example.org", null]])),
            failed("invalidEmail"),
            failed("generic"),
            failed("generic"),
            failed("generic"),
        ]
    );
    let tail = join(&[words(&[0xc23727c9, 2]), text("new@example.org")]);
    let sent = requests(&output[0], UPDATE).remove(0);
    let mut reader = Reader(&sent);
    assert_eq!(reader.word(), 0xa59b102f);
    reader.proof();
    reader.expect(&tail);
    reader.end();
    assert_eq!(
        requests(&output[1], UPDATE),
        vec![join(&[words(&[0xa59b102f, 0x9880f658]), tail])]
    );
    assert_eq!(requests(&output[5], UPDATE), Vec::<Bytes>::new());
}

#[test]
fn temporary_password_token_is_requested_for_the_period() {
    let reply = join(&[
        words(&[0xdb64fd34]),
        blob(&[9, 8, 7]),
        words(&[1_900_000_100]),
    ]);
    let weak = State {
        current: Some(unknown()),
        ..State::none()
    };
    let case = |action: &str, get: Value, token: Value| {
        (
            vec![json!([action, PASSWORD, 600, true])],
            json!({(GET):[get],(TOKEN):[token]}),
        )
    };
    let set = json!(State::set().bytes());
    let output = observe(vec![
        case("token", set.clone(), json!(reply)),
        case("token", set.clone(), json!("PASSWORD_HASH_INVALID")),
        case("token", set.clone(), json!("FLOOD_WAIT_2")),
        case("token", set.clone(), json!("OTHER")),
        case("token", json!(State::none().bytes()), json!("UNUSED")),
        case("tokenRpc", json!(State::none().bytes()), json!("UNUSED")),
        case("tokenRpc", json!(weak.bytes()), json!("UNUSED")),
        case("tokenRpc", set, json!(reply)),
    ]);
    let results: Vec<_> = output.iter().map(|o| o["trace"][0].clone()).collect();
    assert_eq!(
        results,
        vec![
            gave(json!([[9, 8, 7], 1_900_000_100, true])),
            failed("invalidPassword"),
            failed("limitExceeded"),
            failed("generic"),
            failed("generic"),
            json!([["error", [400, "NO_PASSWORD"]]]),
            json!([["error", [400, "KDF_ERROR"]]]),
            gave(json!([[9, 8, 7], 1_900_000_100, false])),
        ]
    );
    let sent = requests(&output[0], TOKEN).remove(0);
    let mut reader = Reader(&sent);
    assert_eq!(reader.word(), 0x449e0b51);
    reader.proof();
    assert_eq!(reader.word(), 600);
    reader.end();
}

#[test]
fn account_deletion_attaches_a_proof_only_when_a_password_exists() {
    let case = |password: Value, get: Value, reply: Value| {
        (
            vec![json!(["delete", "forgotten", password])],
            json!({(GET):[get],(DELETE):[reply]}),
        )
    };
    let yes = json!(words(&[YES]));
    let weak = State {
        current: Some(unknown()),
        ..State::none()
    };
    let output = observe(vec![
        case(Value::Null, json!("UNUSED"), yes.clone()),
        case(json!(PASSWORD), json!(State::set().bytes()), yes.clone()),
        case(json!(PASSWORD), json!(State::none().bytes()), yes.clone()),
        case(json!(PASSWORD), json!(weak.bytes()), yes.clone()),
        case(json!(PASSWORD), json!("OTHER"), yes),
        case(Value::Null, json!("UNUSED"), json!("OTHER")),
    ]);
    let results: Vec<_> = output.iter().map(|o| o["trace"][0].clone()).collect();
    assert_eq!(
        results,
        vec![
            done(),
            done(),
            done(),
            failed("generic"),
            failed("generic"),
            failed("generic"),
        ]
    );
    let plain = join(&[words(&[0xa2c0cf74, 0]), text("forgotten")]);
    assert_eq!(requests(&output[0], DELETE), vec![plain.clone()]);
    assert_eq!(requests(&output[0], GET), Vec::<Bytes>::new());
    assert_eq!(requests(&output[2], DELETE), vec![plain]);
    let sent = requests(&output[1], DELETE).remove(0);
    let mut reader = Reader(&sent);
    reader.expect(&join(&[words(&[0xa2c0cf74, 1]), text("forgotten")]));
    reader.proof();
    reader.end();
    for o in &output[3..5] {
        assert_eq!(requests(o, DELETE), Vec::<Bytes>::new());
    }
}

#[test]
fn password_sign_in_authorizes_the_login_account_and_maps_errors() {
    let actions = vec![
        password_case(PASSWORD),
        json!(["state"]),
        json!(["records"]),
    ];
    let case = |get: Value, reply: Value| (actions.clone(), json!({(GET):[get],(CHECK):[reply]}));
    let set = json!(State::set().bytes());
    let weak = State {
        current: Some(unknown()),
        ..State::none()
    };
    let output = observe(vec![
        case(set.clone(), json!(authorized(77, "15550100101"))),
        case(set.clone(), json!(authorized(78, "42777"))),
        case(set.clone(), json!(sign_up_required())),
        case(set.clone(), json!("PASSWORD_HASH_INVALID")),
        case(set.clone(), json!("FLOOD_WAIT_9")),
        case(set, json!("OTHER")),
        case(json!(State::none().bytes()), json!("UNUSED")),
        case(json!(weak.bytes()), json!("UNUSED")),
    ]);
    let pending = json!([false, true, []]);
    let signed = |peer: i64, extra: &[&str]| {
        let mut attributes = vec!["environment:1", "sortOrder:1"];
        attributes.extend(extra);
        json!([
            gave(Value::Null),
            ["authorized", peer, 2],
            [true, false, [attributes]]
        ])
    };
    assert_eq!(output[0]["trace"], signed(77, &[]));
    assert_eq!(output[1]["trace"], signed(78, &["support"]));
    let outcomes = [
        done(),
        failed("invalidPassword"),
        failed("limitExceeded"),
        failed("generic"),
        failed("generic"),
        failed("generic"),
    ];
    for (o, outcome) in output[2..].iter().zip(outcomes) {
        assert_eq!(o["trace"], json!([outcome, null, pending]));
    }
    let sent = requests(&output[0], CHECK).remove(0);
    let mut reader = Reader(&sent);
    assert_eq!(reader.word(), 0xd18b4d16);
    reader.proof();
    reader.end();
    assert_eq!(requests(&output[6], CHECK), Vec::<Bytes>::new());
    assert_eq!(requests(&output[7], CHECK), Vec::<Bytes>::new());
}

#[test]
fn password_recovery_sets_the_new_password_then_signs_in() {
    let actions = |new: Value| {
        vec![
            json!(["recover", "123456", new, false]),
            json!(["state"]),
            json!(["records"]),
        ]
    };
    let case = |new: Value, get: Value, reply: Value| {
        (actions(new), json!({(GET):[get],(RECOVER):[reply]}))
    };
    let open = json!(State::none().bytes());
    let no_next = State {
        next: unknown(),
        ..State::none()
    };
    let replacement = json!(["recovered password", "h", "r@example.org"]);
    let output = observe(vec![
        case(
            replacement.clone(),
            open.clone(),
            json!(authorized(91, "4200")),
        ),
        case(Value::Null, open.clone(), json!(authorized(92, "1555"))),
        case(Value::Null, open.clone(), json!(sign_up_required())),
        case(Value::Null, open.clone(), json!("FLOOD_WAIT_5")),
        case(
            Value::Null,
            open.clone(),
            json!("PASSWORD_RECOVERY_EXPIRED"),
        ),
        case(Value::Null, open, json!("CODE_INVALID")),
        case(replacement, json!(no_next.bytes()), json!("UNUSED")),
        case(Value::Null, json!("OTHER"), json!("UNUSED")),
    ]);
    let pending = json!([false, true, []]);
    assert_eq!(
        output[0]["trace"],
        json!([
            gave(json!("recovered")),
            done(),
            ["authorized", 91, 2],
            [true, false, [["environment:1", "sortOrder:1", "support"]]]
        ])
    );
    assert_eq!(
        output[1]["trace"],
        json!([
            gave(json!("recovered")),
            done(),
            ["authorized", 92, 2],
            [true, false, [["environment:1", "sortOrder:1"]]]
        ])
    );
    assert_eq!(
        output[2]["trace"],
        json!([gave(json!("recovered")), done(), null, pending])
    );
    let errors = [
        "limitExceeded",
        "expired",
        "invalidCode",
        "invalidCode",
        "generic",
    ];
    for (o, error) in output[3..].iter().zip(errors) {
        assert_eq!(o["trace"], json!([failed(error), null, pending]));
    }
    assert_eq!(
        requests(&output[1], RECOVER),
        vec![join(&[words(&[0x37096c70, 0]), text("123456")])]
    );
    let sent = requests(&output[0], RECOVER).remove(0);
    let mut reader = Reader(&sent);
    reader.expect(&join(&[
        words(&[0x37096c70, 1]),
        text("123456"),
        words(&[0xc23727c9, 3]),
    ]));
    check_new_password(&mut reader, "recovered password");
    reader.expect(&join(&[text("h"), text("r@example.org")]));
    reader.end();
    assert_eq!(requests(&output[6], RECOVER), Vec::<Bytes>::new());
}
