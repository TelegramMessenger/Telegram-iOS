#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct PeerId {
    pub namespace: i32,
    pub id: i64,
}

impl PeerId {
    pub fn from_i64(value: i64) -> Self {
        let data = value as u64;
        let low = data & 0xffff_ffff;
        if (data >> 32) == 0x7fff_ffff && low == 0 {
            return Self { namespace: 7, id: 0 };
        }
        let namespace = ((data >> 32) & 7) as i32;
        let high = ((data >> 35) & 0xffff_ffff) << 32;
        let id = if high == 0 && namespace == 3 { i64::from(low as u32 as i32) } else { (high | low) as i64 };
        Self { namespace, id }
    }

    pub fn to_i64(self) -> i64 {
        if self.namespace == 7 && self.id == 0 {
            return 0x7fff_ffff << 32;
        }
        let data = if self.id < 0 {
            u64::from(i32::try_from(self.id).expect("a negative peer id has 32 bits") as u32)
        } else {
            self.id as u64
        };
        let namespace = (self.namespace as u64 & 7) << 32;
        (namespace | (data >> 32) << 35 | (data & 0xffff_ffff)) as i64
    }
}
