mod part;
mod tables;

pub use part::{MarkedThread, Native, Part, Pin};
pub use tables::*;

pub fn successor<const N: usize>(mut key: [u8; N]) -> [u8; N] {
    step_up(&mut key);
    key
}

pub fn step_up(key: &mut [u8]) {
    for byte in key.iter_mut().rev() {
        *byte = byte.wrapping_add(1);
        if *byte != 0 {
            break;
        }
    }
}

pub fn predecessor(key: &[u8]) -> Vec<u8> {
    let Some(place) = key.iter().rposition(|byte| *byte != 0) else {
        return key[..key.len().saturating_sub(1)].to_vec();
    };
    let mut result = key.to_vec();
    result[place] -= 1;
    result[place + 1..].fill(0xff);
    result
}

pub fn range<const N: usize>(prefix: [u8; N]) -> ([u8; N], [u8; N]) {
    (prefix, successor(prefix))
}

pub fn tag_summary_key(key: TagSummaryKey, thread: Option<i64>, custom_tag: Option<&[u8]>) -> Vec<u8> {
    with_custom_tag(&key.to_bytes(), thread, custom_tag)
}

pub fn stale_tag_summary_key(key: StaleTagSummaryKey, thread: Option<i64>, custom_tag: Option<&[u8]>) -> Vec<u8> {
    with_custom_tag(&key.to_bytes(), thread, custom_tag.filter(|tag| !tag.is_empty()))
}

fn with_custom_tag(key: &[u8], thread: Option<i64>, custom_tag: Option<&[u8]>) -> Vec<u8> {
    if thread.is_none() && custom_tag.is_none() {
        return key.to_vec();
    }
    [key, &thread.unwrap_or(0).to_be_bytes(), custom_tag.unwrap_or(&[])].concat()
}
