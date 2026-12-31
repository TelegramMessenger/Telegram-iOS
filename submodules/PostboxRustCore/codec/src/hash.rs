const SEED: u32 = 0xf7ca_7fd2;

pub const fn type_hash(name: &str) -> i32 {
    let bytes = name.as_bytes();
    let mut length = 0;
    while length < bytes.len() && bytes[length] != 0 {
        length += 1;
    }
    murmur(bytes, length)
}

pub const fn hash32(bytes: &[u8]) -> i32 {
    murmur(bytes, bytes.len())
}

const fn murmur(bytes: &[u8], length: usize) -> i32 {
    let mut hash = SEED;
    let mut place = 0;
    while place + 4 <= length {
        let word = u32::from_le_bytes([bytes[place], bytes[place + 1], bytes[place + 2], bytes[place + 3]]);
        hash = (hash ^ scramble(word)).rotate_left(13).wrapping_mul(5).wrapping_add(0xe654_6b64);
        place += 4;
    }
    let mut tail = 0;
    let mut shift = 0;
    while place < length {
        tail |= (bytes[place] as u32) << shift;
        shift += 8;
        place += 1;
    }
    hash ^= scramble(tail) ^ length as u32;
    hash = (hash ^ (hash >> 16)).wrapping_mul(0x85eb_ca6b);
    hash = (hash ^ (hash >> 13)).wrapping_mul(0xc2b2_ae35);
    (hash ^ (hash >> 16)) as i32
}

const fn scramble(word: u32) -> u32 {
    word.wrapping_mul(0xcc9e_2d51).rotate_left(15).wrapping_mul(0x1b87_3593)
}
