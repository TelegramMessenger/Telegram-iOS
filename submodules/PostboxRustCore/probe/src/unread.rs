use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::{unread_count, ReadPosition, ReadState, ReadSync};
use serde_json::{json, Value};

use crate::fixtures::object;
use crate::{int, list, long, text, unsupported, Probe};

pub fn flag(value: &Value) -> bool {
    value.as_bool().unwrap_or_else(|| value.as_i64().is_some_and(|value| value != 0))
}

pub fn fields(namespace: i32, state: &ReadState) -> Value {
    let (count, mark) = (state.count, state.is_marked_unread);
    match state.position {
        ReadPosition::Ids { incoming, outgoing, known } => json!([namespace, incoming, outgoing, known, count, mark]),
        ReadPosition::Indices { incoming, outgoing } => {
            json!([namespace, incoming.id.id, incoming.timestamp, outgoing.id.id, outgoing.timestamp, count, mark])
        }
    }
}

fn state(tx: &Transaction, peer: PeerId) -> Value {
    let states = tx.tables().history.read_states.get(peer).unwrap_or_default();
    let sync = tx.read_sync(peer).map(|sync| match sync {
        ReadSync::Validate => "validate",
        ReadSync::Push { then_validate: true, .. } => "push-sync",
        ReadSync::Push { then_validate: false, .. } => "push",
    });
    json!([states.iter().map(|(namespace, state)| fields(*namespace, state)).collect::<Vec<_>>(), sync])
}

fn delta(tx: &Transaction, peer: PeerId) -> Value {
    let states = &tx.tables().history.read_states;
    let previous = states.altered().get(&peer).map(unread_count);
    let current = states.get(peer).as_ref().map_or(0, unread_count);
    json!(previous.map(|previous| current - previous).filter(|delta| *delta != 0))
}

fn message(id: MessageId, row: &Value) -> StoreMessage {
    let mut message = StoreMessage::new(id, int(&row[1]));
    message.data.text = "chat".to_owned();
    message.data.thread = row.get(3).map(long);
    message.data.flags = if flag(&row[2]) { flags::INCOMING } else { 0 };
    message
}

fn step(tx: &mut Transaction, a: &Value) -> Option<Value> {
    let peer = PeerId::from_i64(long(&a[1]));
    let id = |id: &Value, namespace| MessageId { peer, namespace, id: int(id) };
    let index = |id: MessageId, timestamp: &Value| MessageIndex { id, timestamp: int(timestamp) };
    let ids = |ids: Vec<MessageId>| Some(ids.iter().map(|id| id.id).collect());
    let mut reset = |namespace, position, count: &Value, mark: &Value| {
        let state = ReadState { position, count: int(count), is_marked_unread: flag(mark) };
        tx.reset_read_states(&[(peer, [(namespace, state)].into())].into());
    };
    match text(&a[0]) {
        "peer" if flag(&a[2]) => unsupported("unread forum"),
        "peer" => {
            let fixture = object(&json!([a[1], "chat", a.get(3), null, false, null]));
            tx.update_peer(peer, |_| Some(fixture));
        }
        "messages" => {
            tx.add_messages(list(&a[2]).iter().map(|row| message(id(&row[0], 0), row)).collect());
        }
        "ids" => {
            let position = ReadPosition::Ids { incoming: int(&a[3]), outgoing: 0, known: int(&a[4]) };
            reset(int(&a[2]), position, &a[5], &a[6]);
        }
        "indices" => {
            let position = ReadPosition::Indices {
                incoming: index(id(&a[2], 0), &a[3]),
                outgoing: MessageIndex::lowest_in(peer, 0),
            };
            reset(0, position, &a[4], &a[5]);
        }
        "read" => return ids(tx.read_interactively(index(id(&a[3], int(&a[2])), &a[4]))),
        "out" => return ids(tx.read_outgoing_index(index(id(&a[2], 0), &a[3]))),
        "outId" => tx.read_outgoing(id(&a[2], 0)),
        "ack" => tx.set_read_sync(peer, None),
        "mark" => tx.mark_unread(peer, 0, flag(&a[2]), true),
        "state" => return Some(state(tx, peer)),
        "delta" => return Some(delta(tx, peer)),
        name => unsupported(&format!("unread {name}")),
    }
    None
}

impl Probe {
    pub fn unread(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if let Some(mode) = op[1].as_str() {
            unsupported(&format!("unread {mode}"));
        }
        self.postbox.transaction(|tx| op[1..].iter().filter_map(|action| step(tx, action)).collect())
    }
}
