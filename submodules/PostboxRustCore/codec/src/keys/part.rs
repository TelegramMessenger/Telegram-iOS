use crate::ids::PeerId;

pub trait Part: Copy {
    const SIZE: usize;
    fn put(self, bytes: &mut [u8]);
    fn get(bytes: &[u8]) -> Option<Self>;
}

macro_rules! numbers {
    ($($number:ty)*) => {$(
        impl Part for $number {
            const SIZE: usize = size_of::<$number>();

            fn put(self, bytes: &mut [u8]) {
                bytes.copy_from_slice(&self.to_be_bytes());
            }

            fn get(bytes: &[u8]) -> Option<Self> {
                bytes.try_into().ok().map(<$number>::from_be_bytes)
            }
        }
    )*};
}

numbers!(i8 u8 i32 u32 i64);

impl Part for PeerId {
    const SIZE: usize = 8;

    fn put(self, bytes: &mut [u8]) {
        self.to_i64().put(bytes);
    }

    fn get(bytes: &[u8]) -> Option<Self> {
        i64::get(bytes).map(PeerId::from_i64)
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Native(pub u16);

impl Part for Native {
    const SIZE: usize = 2;

    fn put(self, bytes: &mut [u8]) {
        bytes.copy_from_slice(&self.0.to_le_bytes());
    }

    fn get(bytes: &[u8]) -> Option<Self> {
        bytes.try_into().ok().map(u16::from_le_bytes).map(Native)
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Pin(Native);

impl Pin {
    pub const NONE: Pin = Pin(Native(0));
    pub const HIGHEST: Pin = Pin(Native(u16::MAX));

    pub fn at(index: u16) -> Option<Pin> {
        (u16::MAX - 1).checked_sub(index).map(Native).map(Pin)
    }

    pub fn index(self) -> Option<u16> {
        if self == Pin::NONE {
            None
        } else {
            (u16::MAX - 1).checked_sub(self.0 .0)
        }
    }
}

impl Part for Pin {
    const SIZE: usize = 2;

    fn put(self, bytes: &mut [u8]) {
        self.0.put(bytes);
    }

    fn get(bytes: &[u8]) -> Option<Self> {
        Native::get(bytes).map(Pin)
    }
}

impl Part for Option<i64> {
    const SIZE: usize = 8;

    fn put(self, bytes: &mut [u8]) {
        self.unwrap_or(0).put(bytes);
    }

    fn get(bytes: &[u8]) -> Option<Self> {
        i64::get(bytes).map(|thread| Some(thread).filter(|thread| *thread != 0))
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct MarkedThread(pub Option<i64>);

impl Part for MarkedThread {
    const SIZE: usize = 9;

    fn put(self, bytes: &mut [u8]) {
        self.0.put(&mut bytes[..8]);
        bytes[8] = self.0.is_some().into();
    }

    fn get(bytes: &[u8]) -> Option<Self> {
        let (mark, thread) = bytes.split_last()?;
        Some(MarkedThread(if *mark == 0 { None } else { Some(i64::get(thread)?) }))
    }
}
