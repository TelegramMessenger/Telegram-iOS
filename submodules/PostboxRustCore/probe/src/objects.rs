use postbox_codec::coding::{Object, Reader, Writer};
use postbox_codec::type_hash;
use serde_json::{json, Value};

use crate::{bytes, hex, int, list, long, text};

#[derive(Clone, Copy)]
enum Kind {
    Flag,
    Int,
    Long,
    Text,
    Bytes,
    Ints,
    Longs,
    Texts,
    BytesList,
}

use Kind::{Bytes, BytesList, Flag, Int, Ints, Long, Longs, Text, Texts};

pub struct Class {
    hash: i32,
    fields: &'static [(&'static str, Kind)],
}

const fn class(name: &str, fields: &'static [(&'static str, Kind)]) -> Class {
    Class { hash: type_hash(name), fields }
}

pub const PEER: Class =
    class("FixturePeer", &[("i", Long), ("t", Text), ("c", Long), ("a", Long), ("o", Flag), ("f", Flag)]);
pub const EXTRA_PEER: Class = class("AuditExtraPeer", &[("i", Long), ("a", Long)]);
pub const TIMING_PEER: Class = class("TimingPeer", &[("i", Long), ("t", Long)]);
pub const IDENTITY_PEER: Class = class(
    "IdentityPeer",
    &[
        ("i", Long),
        ("n", Text),
        ("a", Texts),
        ("o", Flag),
        ("l", Text),
        ("p", Text),
        ("a1", Long),
        ("a2", Long),
        ("c", Long),
        ("s", Long),
    ],
);
pub const CACHED_DATA: Class = class("FixtureCachedPeerData", &[("p", Longs), ("ap", Long), ("an", Int), ("ai", Int)]);
pub const IDENTITY_CACHE: Class = class("IdentityCache", &[("p", Longs), ("m", Longs)]);
pub const PRESENCE: Class = class("ProbePresence", &[("v", Int)]);
pub const IDENTITY_PRESENCE: Class = class("IdentityPresence", &[("i", Int)]);
pub const SETTINGS: Class = class("ProbePeerSettings", &[("v", Int), ("r", Int)]);
pub const DATED_SETTINGS: Class = class("PostgapsSettings", &[("v", Int), ("d", Int)]);
pub const IDENTITY_SETTINGS: Class = class("IdentitySettings", &[("i", Int)]);
pub const CHAT_STATE: Class = class("ProbeChatState", &[("l", Text), ("c", Int)]);
pub const FOLDER_ITEM: Class = class("ProbeFolderItem", &[("p", Long), ("h", Flag)]);
pub const LINKS: Class = class("ReplayLinks", &[("n", Ints)]);
pub const TAG: Class = class("FixtureTag", &[("t", Bytes)]);
pub const TIME: Class = class("TimingAttribute", &[("g", Int), ("t", Int)]);
pub const COUNTED: Class = class("CounterAttribute", &[("k", Int)]);
pub const REFERENCE: Class = class("GroupReference", &[("p", Long), ("n", Int), ("i", Int)]);
pub const REPLY: Class = class("HoldbackReply", &[("p", Long), ("i", Int)]);
pub const MEDIA: Class = class("ProbeReferenceMedia", &[("id", Long), ("label", Text)]);
pub const INTEREST_MEDIA: Class = class("ProbeInterestMedia", &[("id", Long), ("label", Text)]);
pub const SHARED_MEDIA: Class = class("InterestEdgeMedia", &[("l", Text), ("p", Long)]);
pub const ATTACHMENT: Class = class("ReplayAttachment", &[("l", Text), ("p", Long)]);
pub const GAP_MEDIA: Class = class("GapMedia", &[("n", Long)]);
pub const LAST_ATTACHMENT: Class = class("LastAttachment", &[("n", Long), ("r", Int)]);
pub const LINKED_MEDIA: Class = class("TableExtraMedia", &[("n", Long), ("r", Longs)]);
pub const PENDING_MEDIA: Class = class("OpenedgeMedia", &[("p", Flag)]);
pub const PENDING_READ: Class = class("FixturePendingRead", &[]);
pub const PAYLOAD: Class = class("OpsPayload", &[("v", Text)]);
pub const RECORD: Class = class("MaintenanceRecord", &[("l", Text)]);
pub const LIST_VALUE: Class = class("ListFixtureValue", &[("v", Text)]);
pub const LIST_ITEM: Class = class("ListFixtureItem", &[("i", Int), ("d", Long), ("v", Text), ("k", BytesList)]);
pub const LEAF: Class = class("P3FmtLeaf", &[("k", Int), ("v", Text)]);
pub const LIST_REVISION: Class = class("P3FmtUnorderedMeta", &[("r", Int)]);
pub const ACCOUNT_STATE: Class = class("P3FmtRawState", &[("s", Int)]);
pub const MUTED_SETTINGS: Class = class("P3FmtNotifSettings", &[("m", Flag)]);

const CLASSES: [Class; 36] = [
    PEER,
    EXTRA_PEER,
    TIMING_PEER,
    IDENTITY_PEER,
    CACHED_DATA,
    IDENTITY_CACHE,
    PRESENCE,
    IDENTITY_PRESENCE,
    SETTINGS,
    DATED_SETTINGS,
    IDENTITY_SETTINGS,
    CHAT_STATE,
    FOLDER_ITEM,
    LINKS,
    TAG,
    TIME,
    COUNTED,
    REFERENCE,
    REPLY,
    MEDIA,
    INTEREST_MEDIA,
    SHARED_MEDIA,
    ATTACHMENT,
    GAP_MEDIA,
    LAST_ATTACHMENT,
    LINKED_MEDIA,
    PENDING_MEDIA,
    PENDING_READ,
    PAYLOAD,
    RECORD,
    LIST_VALUE,
    LIST_ITEM,
    LEAF,
    LIST_REVISION,
    ACCOUNT_STATE,
    MUTED_SETTINGS,
];

impl Class {
    pub fn object(&self, value: &Value) -> Vec<u8> {
        let mut writer = Writer::new();
        writer.object("_", self.hash, |writer| {
            for (place, (key, kind)) in self.fields.iter().enumerate() {
                let value = if self.fields.len() == 1 { value } else { &value[place] };
                write(writer, key, *kind, value);
            }
        });
        writer.finish().expect("short keys")
    }

    pub fn is(&self, object: &[u8]) -> bool {
        root(object).hash == self.hash
    }
}

fn write(writer: &mut Writer, key: &str, kind: Kind, value: &Value) {
    match kind {
        Flag => writer.bool(key, value == true),
        _ if value.is_null() => {}
        Int => writer.i32(key, int(value)),
        Long => writer.i64(key, long(value)),
        Text => writer.str(key, text(value)),
        Bytes => writer.bytes(key, &bytes(value)),
        Ints => writer.i32s(key, &list(value).iter().map(int).collect::<Vec<_>>()),
        Longs => writer.i64s(key, &list(value).iter().map(long).collect::<Vec<_>>()),
        Texts => writer.strings(key, &list(value).iter().map(text).collect::<Vec<_>>()),
        BytesList => writer.byte_arrays(key, &list(value).iter().map(bytes).collect::<Vec<_>>()),
    }
}

fn read(reader: &mut Reader, key: &str, kind: Kind) -> Value {
    match kind {
        Flag => json!(reader.bool(key)),
        Int => json!(reader.i32(key)),
        Long => json!(reader.i64(key)),
        Text => json!(reader.str(key)),
        Bytes => json!(reader.bytes(key).map(hex)),
        Ints => json!(reader.i32s(key).map(Vec::from_iter)),
        Longs => json!(reader.i64s(key).map(Vec::from_iter)),
        Texts => json!(reader.strings(key)),
        BytesList => json!(reader.byte_arrays(key).map(|items| items.into_iter().map(hex).collect::<Vec<_>>())),
    }
}

fn root(object: &[u8]) -> Object<'_> {
    Reader::new(object).object("_").expect("an encoded object")
}

pub fn value(object: &[u8]) -> Value {
    let object = root(object);
    let class = CLASSES.iter().find(|class| class.hash == object.hash).expect("a fixture object");
    let mut reader = object.reader();
    let mut fields = class.fields.iter().map(|(key, kind)| read(&mut reader, key, *kind));
    if class.fields.len() == 1 {
        fields.next().unwrap_or_default()
    } else {
        fields.collect()
    }
}

#[cfg(test)]
mod tests {
    use super::{value, CLASSES};
    use crate::{bytes, hex};
    use serde_json::{json, Value};

    #[test]
    fn objects_have_the_bytes_of_swift() {
        for row in include_str!("objects.txt").lines() {
            let mut parts = row.splitn(3, ' ');
            let (name, encoded, fields) = (parts.next().unwrap(), parts.next().unwrap(), parts.next().unwrap());
            let object = bytes(&json!(encoded));
            let fields: Value = serde_json::from_str(fields).unwrap();
            assert_eq!(value(&object), fields, "{name}");
            let class = CLASSES.iter().find(|class| class.is(&object)).unwrap();
            assert_eq!(hex(&class.object(&fields)), encoded, "{name}");
        }
    }
}
