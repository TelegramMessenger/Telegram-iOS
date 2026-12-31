use std::borrow::Borrow;
use std::fmt;
use std::ops::Deref;

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord, Hash, Default)]
pub struct Key(Vec<u8>);

impl Key {
    pub fn new() -> Self {
        Self(Vec::new())
    }

    pub fn from_i64(value: i64) -> Self {
        Self(value.to_be_bytes().to_vec())
    }

    pub fn with_i32(mut self, value: i32) -> Self {
        self.0.extend_from_slice(&value.to_be_bytes());
        self
    }

    pub fn with_u32(mut self, value: u32) -> Self {
        self.0.extend_from_slice(&value.to_be_bytes());
        self
    }

    pub fn with_i64(mut self, value: i64) -> Self {
        self.0.extend_from_slice(&value.to_be_bytes());
        self
    }

    pub fn with_u8(mut self, value: u8) -> Self {
        self.0.push(value);
        self
    }

    pub fn with_i8(self, value: i8) -> Self {
        self.with_u8(value as u8)
    }

    pub fn with_native_u16(mut self, value: u16) -> Self {
        self.0.extend_from_slice(&value.to_ne_bytes());
        self
    }

    pub fn with_bytes(mut self, value: &[u8]) -> Self {
        self.0.extend_from_slice(value);
        self
    }

    pub fn into_bytes(self) -> Vec<u8> {
        self.0
    }

    pub fn successor(&self) -> Self {
        let mut bytes = self.0.clone();
        for byte in bytes.iter_mut().rev() {
            let (value, carry) = byte.overflowing_add(1);
            *byte = value;
            if !carry {
                break;
            }
        }
        Self(bytes)
    }

    pub fn predecessor(&self) -> Self {
        let mut bytes = self.0.clone();
        for byte in bytes.iter_mut().rev() {
            let (value, borrow) = byte.overflowing_sub(1);
            *byte = value;
            if !borrow {
                return Self(bytes);
            }
        }
        self.prefix(self.len().saturating_sub(1))
    }

    pub fn prefix(&self, length: usize) -> Self {
        Self(self.0[..length].to_vec())
    }

    pub fn is_prefix_of(&self, other: &[u8]) -> bool {
        other.starts_with(&self.0)
    }
}

impl From<Vec<u8>> for Key {
    fn from(value: Vec<u8>) -> Self {
        Self(value)
    }
}

impl From<&[u8]> for Key {
    fn from(value: &[u8]) -> Self {
        Self(value.to_vec())
    }
}

impl From<&str> for Key {
    fn from(value: &str) -> Self {
        Self(value.as_bytes().to_vec())
    }
}

impl Deref for Key {
    type Target = [u8];

    fn deref(&self) -> &[u8] {
        &self.0
    }
}

impl Borrow<[u8]> for Key {
    fn borrow(&self) -> &[u8] {
        &self.0
    }
}

impl fmt::Debug for Key {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        self.0.iter().try_for_each(|byte| write!(f, "{byte:02x}"))
    }
}

pub trait KeyBytes {
    fn i32_at(&self, offset: usize) -> i32;
    fn u32_at(&self, offset: usize) -> u32;
    fn i64_at(&self, offset: usize) -> i64;
    fn native_u16_at(&self, offset: usize) -> u16;
}

fn part<const N: usize>(bytes: &[u8], offset: usize) -> [u8; N] {
    bytes[offset..offset + N].try_into().expect("the slice has the requested length")
}

impl KeyBytes for [u8] {
    fn i32_at(&self, offset: usize) -> i32 {
        i32::from_be_bytes(part(self, offset))
    }

    fn u32_at(&self, offset: usize) -> u32 {
        u32::from_be_bytes(part(self, offset))
    }

    fn i64_at(&self, offset: usize) -> i64 {
        i64::from_be_bytes(part(self, offset))
    }

    fn native_u16_at(&self, offset: usize) -> u16 {
        u16::from_ne_bytes(part(self, offset))
    }
}
