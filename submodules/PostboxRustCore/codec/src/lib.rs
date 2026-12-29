#![forbid(unsafe_code)]

pub mod coding;
mod hash;
pub mod json;

pub use hash::{hash32, type_hash};
