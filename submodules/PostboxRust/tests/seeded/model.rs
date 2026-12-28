use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
#[path = "content.rs"]
mod content;
#[path = "core.rs"]
mod core;
#[path = "social.rs"]
mod social;

struct Rng(u64);

impl Rng {
    fn new(seed: u64) -> Self {
        Self(seed)
    }
    fn pick(&mut self, n: usize) -> usize {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        ((z ^ (z >> 31)) % n as u64) as usize
    }
}

pub fn sequence(domain: u8, seed: u64) -> Vec<(Value, Value)> {
    match domain {
        1..=4 => core::sequence(domain, seed),
        5..=10 => social::sequence(domain, seed),
        11..=15 => content::sequence(domain, seed),
        _ => unreachable!(),
    }
}

pub fn seed_at(index: usize) -> u64 {
    [0x10000u64, 0x20000, 0x30000, 0x40000][index % 4] + (index / 4) as u64
}
