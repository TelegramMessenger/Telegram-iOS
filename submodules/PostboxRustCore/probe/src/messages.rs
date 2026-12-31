use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::{StoreMessage, StoredMessage};
use postbox_core::postbox::{Error, Transaction};
use serde_json::{json, Value};

use crate::{int, list, long, text, Probe};

fn fields(message: &StoredMessage) -> Value {
    let id = message.index.id;
    json!([
        id.peer.to_i64(),
        id.namespace,
        id.id,
        message.index.timestamp,
        message.text,
        message.grouping_key,
        message.tags,
        message.stable_version
    ])
}

fn flag(value: &Value) -> bool {
    value.as_bool().unwrap_or_else(|| long(value) != 0)
}

fn message(id: MessageId, a: &Value) -> StoreMessage {
    let mut message = StoreMessage::new(id, int(&a[2]));
    message.data.text = text(&a[3]).to_owned();
    message.data.grouping_key = a[4].as_i64();
    message.data.tags = long(&a[5]) as u32;
    message
}

impl Probe {
    pub fn messages(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let (peer, namespace) = (PeerId::from_i64(long(&op[1])), int(&op[2]));
        self.postbox.transaction(|tx| {
            let mut reads = Vec::new();
            op[3..].iter().for_each(|action| perform(action, peer, namespace, tx, &mut reads));
            reads
        })
    }
}

fn perform(a: &Value, peer: PeerId, namespace: i32, tx: &mut Transaction, reads: &mut Vec<Value>) {
    let id = |value: &Value| MessageId { peer, namespace, id: int(value) };
    let ids = |value: &Value| -> Vec<_> { list(value).iter().map(id).collect() };
    let global = |value: &Value| -> Vec<_> { list(value).iter().map(int).collect() };
    match text(&a[0]) {
        "add" => {
            tx.add_messages(vec![message(id(&a[1]), a)]);
        }
        "edit" => tx.update_message(id(&a[1]), |_| Some(message(id(&a[1]), a))),
        "skip" => tx.update_message(id(&a[1]), |message| {
            reads.push(fields(message));
            None
        }),
        "get" => reads.push(tx.message(id(&a[1])).as_ref().map_or(Value::Null, fields)),
        "exists" => reads.push(json!(tx.message_exists(id(&a[1])))),
        "ids" => {
            let range = int(&a[1])..=int(&a[2]);
            let ids = tx.message_ids_in_range(peer, namespace, &range, long(&a[3]), flag(&a[4]));
            reads.push(json!(ids));
        }
        "top" => reads.push(json!(tx.top_message_id(peer, namespace))),
        "at" => {
            let index = tx.tables().history.at_position(peer, namespace, long(&a[1]) as usize);
            reads.push(json!(index.map(|index| index.id.id)));
        }
        "exact" => {
            let id = tx.tables().history.at_timestamp(peer, namespace, int(&a[1]));
            reads.push(json!(id.map(|id| id.id)));
        }
        "closest" => {
            let index = tx.tables().history.closest_to_timestamp(peer, int(&a[1]));
            reads.push(json!(index.map(|index| index.id.id)));
        }
        "group" => {
            let group = tx.tables().history.group(id(&a[1]), 0);
            let ids = |group: Vec<StoredMessage>| group.iter().map(|message| message.index.id.id).collect::<Vec<_>>();
            reads.push(json!(group.map(ids)));
        }
        "regroup" => tx.set_grouping_key(&ids(&a[1]), long(&a[2])),
        "global" => {
            let ids = tx.global_message_ids(&global(&a[1]));
            reads.push(ids.iter().map(|id| json!([id.peer.to_i64(), id.id])).collect());
        }
        "delete-global" => tx.delete_messages_with_global_ids(&global(&a[1]), |_| {}),
        "stored" => {
            let mut ids = ids(&a[1]);
            ids.retain(|id| tx.message_exists(*id));
            ids.sort();
            ids.dedup();
            reads.push(ids.iter().map(|id| id.id).collect());
        }
        "delete" => tx.delete_messages(&ids(&a[1]), |_| {}),
        "deleteRange" => tx.delete_message_range(peer, namespace, &(int(&a[1])..=int(&a[2])), |_| {}),
        "recent" => reads.push(json!(tx.was_message_deleted_recently(id(&a[1])))),
        "forget" => tx.forget_deleted_messages(peer),
        "search" => {
            let peer = if flag(&a[3]) { None } else { Some(peer) };
            let found = tx.search_messages(peer, text(&a[1]), a[2].as_u64().map(|tags| tags as u32));
            let mut ids: Vec<_> = found.iter().map(|message| message.index.id).collect();
            ids.sort_by_key(|id| (id.peer.to_i64(), id.namespace, id.id));
            reads.push(ids.iter().map(|id| json!([id.peer.to_i64(), id.namespace, id.id])).collect());
        }
        name => crate::unsupported(&format!("messages {name}")),
    }
}
