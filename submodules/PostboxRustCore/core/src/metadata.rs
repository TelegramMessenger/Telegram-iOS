use std::rc::Rc;

use crate::key::Key;
use crate::value_box::{TableSpec, ValueBox};

const USER_VERSION: i64 = 1;
const STATE: i64 = 2;
const TRANSACTION_STATE_VERSION: i64 = 3;
const MASTER_CLIENT_ID: i64 = 4;
const REMOTE_CONTACT_COUNT: i64 = 6;
const MESSAGE_COUNTERS_CONVERTED: i64 = 7;
const MEDIA_ENCRYPTION_KEY: i64 = 8;

#[derive(Clone, PartialEq, Eq)]
pub struct MediaEncryptionKey {
    pub id: u32,
    pub key: [u8; 32],
}

impl MediaEncryptionKey {
    pub fn new(id: u32, key: &[u8]) -> Option<Self> {
        Some(Self { id, key: key.try_into().ok()? })
    }
}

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

    pub fn state(&self) -> Option<Vec<u8>> {
        self.value_box.get(self.spec, &Key::from_i64(STATE))
    }

    pub fn set_state(&self, state: &[u8]) {
        self.write(STATE, state);
    }

    pub fn transaction_state_version(&self) -> i64 {
        self.read(TRANSACTION_STATE_VERSION).map_or(0, i64::from_le_bytes)
    }

    pub fn increment_transaction_state_version(&self) -> i64 {
        let version = self.transaction_state_version() + 1;
        self.write(TRANSACTION_STATE_VERSION, &version.to_le_bytes());
        version
    }

    pub fn master_client_id(&self) -> i64 {
        self.read(MASTER_CLIENT_ID).map_or(0, i64::from_le_bytes)
    }

    pub fn set_master_client_id(&self, id: i64) {
        self.write(MASTER_CLIENT_ID, &id.to_le_bytes());
    }

    pub fn remote_contact_count(&self) -> i32 {
        self.read(REMOTE_CONTACT_COUNT).map_or(0, i32::from_le_bytes)
    }

    pub fn set_remote_contact_count(&self, count: i32) {
        self.write(REMOTE_CONTACT_COUNT, &count.to_le_bytes());
    }

    pub fn message_counters_converted(&self) -> bool {
        self.read::<1>(MESSAGE_COUNTERS_CONVERTED).is_some_and(|flag| flag[0] != 0)
    }

    pub fn set_message_counters_converted(&self, converted: bool) {
        self.write(MESSAGE_COUNTERS_CONVERTED, &[u8::from(converted)]);
    }

    pub fn media_encryption_key(&self) -> Option<MediaEncryptionKey> {
        let value = self.value_box.get(self.spec, &Key::from_i64(MEDIA_ENCRYPTION_KEY))?;
        let (id, key) = value.split_first_chunk()?;
        MediaEncryptionKey::new(u32::from_le_bytes(*id), key)
    }

    pub fn set_media_encryption_key(&self, key: &MediaEncryptionKey) {
        self.write(MEDIA_ENCRYPTION_KEY, &[&key.id.to_le_bytes()[..], &key.key].concat());
    }
}
