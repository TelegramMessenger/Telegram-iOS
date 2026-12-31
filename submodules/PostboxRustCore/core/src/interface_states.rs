use std::collections::BTreeMap;
use std::rc::Rc;

use postbox_codec::coding::{Reader, Writer};
use postbox_codec::type_hash;

use crate::buffer::encode_codable;
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::key::{Key, KeyBytes};
use crate::peers::peer_key;
use crate::postbox::{Changes, Tables, Transaction};
use crate::value_box::{TableSpec, ValueBox};
use crate::view::assign;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct InterfaceState {
    pub override_timestamp: Option<i32>,
    pub scroll_index: Option<MessageIndex>,
    pub associated_messages: Vec<MessageId>,
    pub data: Option<Vec<u8>>,
}

fn write_id(writer: &mut Writer, id: MessageId) {
    writer.object("peerId", type_hash("PeerId"), |writer| writer.i64("iv", id.peer.to_i64()));
    writer.i32("namespace", id.namespace);
    writer.i32("id", id.id);
}

fn read_id(mut reader: Reader) -> Option<MessageId> {
    let peer = PeerId::from_i64(reader.object("peerId")?.reader().i64("iv")?);
    Some(MessageId { peer, namespace: reader.i32("namespace")?, id: reader.i32("id")? })
}

impl InterfaceState {
    fn encode(&self) -> Vec<u8> {
        encode_codable(|writer| {
            if let Some(timestamp) = self.override_timestamp {
                writer.i32("overrideChatTimestamp", timestamp);
            }
            if let Some(index) = self.scroll_index {
                writer.object("historyScrollMessageIndex", type_hash("MessageIndex"), |writer| {
                    writer.object("id", type_hash("MessageId"), |writer| write_id(writer, index.id));
                    writer.i32("timestamp", index.timestamp);
                });
            }
            writer.objects("associatedMessageIds", |items| {
                for id in &self.associated_messages {
                    items.push(type_hash("MessageId"), |writer| write_id(writer, *id));
                }
            });
            if let Some(data) = &self.data {
                writer.bytes("data", data);
            }
        })
    }

    fn decode(value: &[u8]) -> Option<Self> {
        let mut reader = Reader::new(value);
        let index = |mut index: Reader| {
            Some(MessageIndex { id: read_id(index.object("id")?.reader())?, timestamp: index.i32("timestamp")? })
        };
        let messages = reader.objects_or_empty("associatedMessageIds").unwrap_or_default();
        Some(Self {
            associated_messages: messages.map(|id| read_id(id.reader())).collect::<Option<_>>()?,
            override_timestamp: reader.i32("overrideChatTimestamp"),
            scroll_index: reader.object("historyScrollMessageIndex").and_then(|object| index(object.reader())),
            data: reader.bytes("data").map(<[u8]>::to_vec),
        })
    }
}

pub struct InterfaceStateTables {
    value_box: Rc<ValueBox>,
    chats: TableSpec,
    threads: TableSpec,
}

impl InterfaceStateTables {
    pub fn new(value_box: Rc<ValueBox>, chats: i32, threads: i32) -> Self {
        Self { value_box, chats: TableSpec::int64(chats), threads: TableSpec::binary(threads) }
    }

    fn row(&self, peer: PeerId, thread: Option<i64>) -> (TableSpec, Key) {
        match thread {
            Some(thread) => (self.threads, peer_key(peer).with_i64(thread)),
            None => (self.chats, peer_key(peer)),
        }
    }

    pub fn get(&self, peer: PeerId, thread: Option<i64>) -> Option<InterfaceState> {
        let (spec, key) = self.row(peer, thread);
        self.value_box.get(spec, &key).as_deref().and_then(InterfaceState::decode)
    }

    pub fn of_threads(&self, peer: PeerId) -> BTreeMap<i64, InterfaceState> {
        let start = peer_key(peer);
        let mut states = BTreeMap::new();
        self.value_box.range(self.threads, &start, &start.successor(), 0, |key, value| {
            states.extend(InterfaceState::decode(value).map(|state| (key.i64_at(8), state)));
            true
        });
        states
    }

    pub fn set(&self, peer: PeerId, thread: Option<i64>, state: Option<&InterfaceState>) -> bool {
        let current = self.get(peer, thread);
        if current.as_ref() == state {
            return false;
        }
        let (spec, key) = self.row(peer, thread);
        match state {
            Some(state) => self.value_box.set(spec, &key, &state.encode()),
            None => self.value_box.remove(spec, &key, false),
        }
        let timestamp = |state: Option<&InterfaceState>| state.map(|state| state.override_timestamp);
        thread.is_some() || timestamp(current.as_ref()) != timestamp(state)
    }
}

impl Transaction<'_> {
    pub fn set_interface_state(&mut self, peer: PeerId, thread: Option<i64>, state: Option<&InterfaceState>) {
        let is_updated = self.tables.interface_states.set(peer, thread, state);
        if is_updated || thread.is_some() {
            self.changes.interface_states.insert(peer);
        }
    }
}

pub struct InterfaceStateView {
    peer: PeerId,
    state: Option<InterfaceState>,
}

impl InterfaceStateView {
    pub fn new(tables: &Tables, peer: PeerId) -> Self {
        Self { peer, state: tables.interface_states.get(peer, None) }
    }

    pub fn state(&self) -> Option<&InterfaceState> {
        self.state.as_ref()
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        changes.interface_states.contains(&self.peer)
            && assign(&mut self.state, tables.interface_states.get(self.peer, None))
    }
}
