use postbox_core::counters::{CounterKey, POLL_VOTE};
use postbox_core::host::{AttributeInfo, MediaInfo};
use postbox_core::ids::{MediaId, MessageId, MessageIndex, PeerId};
use postbox_core::interface_states::InterfaceState;
use postbox_core::message::{flags, StoreMessage};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::{ReadPosition, ReadState};
use postbox_core::seed::Seed;
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::objects::{value, LAST_ATTACHMENT};
use crate::{bytes, hex, int, list, long, open_own, text, unsupported, Fixtures, Probe};

const PEER: PeerId = PeerId { namespace: 0, id: 920 };
const TIMER: u16 = 81;

fn media_id(id: i64) -> MediaId {
    MediaId { namespace: 41, id }
}

pub fn media_info(fields: &Value) -> MediaInfo {
    MediaInfo { id: fields[0].as_i64().map(media_id), is_likely_to_be_updated: true, ..MediaInfo::default() }
}

pub fn attribute_info(fields: &Value) -> AttributeInfo {
    AttributeInfo { timestamp: Some((TIMER, int(&fields[1]))), ..AttributeInfo::default() }
}

fn attachment(fields: &Value) -> Vec<u8> {
    let id = Some(&fields[0]).filter(|id| **id != 0);
    LAST_ATTACHMENT.object(&json!([id, fields[1]]))
}

fn message(id: MessageId, a: &Value) -> StoreMessage {
    let mut message = text_message(id, int(&a[3]), "value");
    let options = &a[4];
    message.data.grouping_key = options["group"].as_i64();
    message.data.thread = options["thread"].as_i64();
    message.data.flags = if options["incoming"] == true { flags::INCOMING } else { 0 };
    message.data.attributes.extend(options.get("time").map(|time| attachment(&json!([0, time]))));
    message.media = options["media"].as_array().into_iter().flatten().map(attachment).collect();
    message
}

fn perform(a: &Value, tx: &mut Transaction) -> Option<Value> {
    let in_namespace = |id: &Value| MessageId { peer: PEER, namespace: int(&a[1]), id: int(id) };
    let id = |place: usize| in_namespace(&a[place]);
    let counter = CounterKey { peer: PEER, thread: None, kind: POLL_VOTE };
    let tables = tx.tables();
    Some(match text(&a[0]) {
        "put" => {
            tx.add_messages(vec![message(id(2), a)]);
            return None;
        }
        "edit" => {
            tx.update_message(id(5), |_| Some(message(id(2), a)));
            return None;
        }
        "delete" => {
            tx.delete_messages(&[id(2)], |_| ());
            return None;
        }
        "top" => json!(tables.history.top(PEER).map(|top| (top.id.namespace, top.id.id, top.timestamp))),
        "nearest" => {
            let nearest = tables.history.closest_to_timestamp(PEER, int(&a[1]));
            json!(nearest.map(|nearest| (nearest.id.namespace, nearest.id.id)))
        }
        "timer" => {
            let first = tables.history.time_attributes.first(TIMER);
            json!(first.map(|first| (first.id.namespace, first.id.id, first.timestamp)))
        }
        "media" => {
            let fields = |media: &Vec<u8>| value(media);
            json!(tables.message(id(2)).map(|message| message.media.iter().map(fields).collect::<Vec<_>>()))
        }
        "update" => {
            let updated = tx.update_media(media_id(long(&a[1][0])), Some(&attachment(&a[1])));
            updated.iter().map(|index| index.id.id).collect()
        }
        "group" => {
            tx.set_grouping_key(&list(&a[2]).iter().map(in_namespace).collect::<Vec<_>>(), 913);
            json!(tx.message(id(3)).and_then(|message| message.grouping_key))
        }
        "reset" => {
            tx.reset_counter(&counter, 1, (0, true), &[]);
            return None;
        }
        "members" => json!(tables.history.counters.members(&counter, -1, 0)),
        "draft" => {
            let state = a[2].as_str().map(|_| InterfaceState { data: Some(bytes(&a[2])), ..InterfaceState::default() });
            let is_changed = tables.interface_states.set(PEER, a[1].as_i64(), state.as_ref());
            let stored = tables.interface_states.get(PEER, a[1].as_i64()).and_then(|state| state.data);
            json!([is_changed, stored.as_deref().map(hex)])
        }
        "evict" => return None,
        name => unsupported(&format!("messagelast {name}")),
    })
}

fn read(tx: &mut Transaction, peer: PeerId) -> Vec<Value> {
    let id = |id| MessageId { peer, namespace: 0, id };
    let index = |number| MessageIndex { id: id(number), timestamp: number * 10 };
    let reset = |tx: &mut Transaction, state| tx.reset_read_states(&[(peer, [(0, state)].into())].into());
    let position = |tx: &Transaction| {
        let states = tx.tables().history.read_states.get(peer).expect("read states");
        match states[&0].position {
            ReadPosition::Ids { incoming, outgoing, .. } => json!([incoming, outgoing]),
            ReadPosition::Indices { incoming, outgoing } => json!([incoming.id.id, outgoing.id.id]),
        }
    };
    let ids = |ids: Vec<MessageId>| -> Value { ids.iter().map(|id| id.id).collect() };
    reset(tx, ReadState::ids(0, 0, 10, 0, false));
    tx.read_incoming(id(2));
    tx.read_outgoing(id(4));
    let by_id = position(tx);
    tx.read_interactively(index(3));
    reset(tx, ReadState::indices(index(0), index(0), 0, false));
    let outgoing = tx.read_outgoing_index(index(6));
    let incoming = tx.read_interactively(index(5));
    vec![by_id, position(tx), ids(outgoing), ids(incoming)]
}

impl Probe {
    pub fn last_messages(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if op[1] != "tx" {
            unsupported(&format!("messagelast {}", text(&op[1])));
        }
        let mut postbox = match self.last_messages.take() {
            Some(postbox) => postbox,
            None => {
                let seed = Seed { chat_namespaces: [0, 1].into(), ..Seed::default() };
                open_own(&self.directory, "messagelast", Fixtures::default(), seed)?
            }
        };
        let reads = postbox.transaction(|tx| op[2..].iter().filter_map(|action| perform(action, tx)).collect());
        self.last_messages = Some(postbox);
        reads
    }

    pub fn message_audit(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let peer = PeerId::from_i64(long(&op[2]));
        self.postbox.transaction(|tx| {
            let next = |namespace| json!(tx.tables().history.metadata.next_message_id(peer, namespace).id);
            match text(&op[1]) {
                "next" => vec![next(1)],
                "allocate" => [0, 1, 0].map(next).into(),
                "read" => read(tx, peer),
                "counter" => {
                    let key = CounterKey { peer, thread: None, kind: POLL_VOTE };
                    tx.reset_counter(&key, 1, (0, true), &[]);
                    let id = MessageId { peer, namespace: 1, id: 5 };
                    for timestamp in [100, 200] {
                        tx.add_messages(vec![text_message(id, timestamp, "audit")]);
                    }
                    let stored = tx.message(id).map(|message| message.index.timestamp);
                    vec![json!(stored), json!(tx.tables().history.counters.members(&key, -1, 0))]
                }
                name => unsupported(&format!("messageaudit {name}")),
            }
        })
    }
}
