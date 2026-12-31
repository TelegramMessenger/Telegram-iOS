use std::rc::Rc;

use crate::key::Key;
use crate::value_box::{TableSpec, ValueBox};

const USER_VERSION: i64 = 1;
const TRANSACTION_STATE_VERSION: i64 = 3;

pub struct MetadataTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

impl MetadataTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::int64(id) }
    }

    fn read<const N: usize>(&self, key: i64) -> Option<[u8; N]> {
        let value = self.value_box.get(self.spec, &Key::from_i64(key))?;
        value.get(..N)?.try_into().ok()
    }

    fn write(&self, key: i64, value: &[u8]) {
        self.value_box.set(self.spec, &Key::from_i64(key), value);
    }

    pub fn user_version(&self) -> Option<i32> {
        self.read(USER_VERSION).map(i32::from_le_bytes)
    }

    pub fn set_user_version(&self, version: i32) {
        self.write(USER_VERSION, &version.to_le_bytes());
    }

    pub fn transaction_state_version(&self) -> i64 {
        self.read(TRANSACTION_STATE_VERSION).map_or(0, i64::from_le_bytes)
    }

    pub fn increment_transaction_state_version(&self) -> i64 {
        let version = self.transaction_state_version() + 1;
        self.write(TRANSACTION_STATE_VERSION, &version.to_le_bytes());
        version
    }
}
