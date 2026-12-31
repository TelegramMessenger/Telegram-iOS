use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::{StoreMessage, StoredMessage};
use postbox_core::postbox::{Error, Transaction};
use serde_json::{json, Value};

use crate::fixtures::{media_id, object, value};
use crate::{int, list, long, text, Probe};

fn message_id(value: &Value) -> MessageId {
    MessageId { peer: PeerId::from_i64(804), namespace: 0, id: int(value) }
}

fn fields(tx: &Transaction, message: &StoredMessage) -> Value {
    let media: Vec<_> = tx.tables().history.message_media(message).iter().map(|media| value(media)).collect();
    json!([message.index.id.id, message.text, media])
}

fn message(a: &Value) -> StoreMessage {
    let id = message_id(&a[1]);
    let mut message = StoreMessage::new(id, 200 + id.id);
    message.data.text = text(&a[2]).to_owned();
    message.data.grouping_key = a[4].as_i64();
    message.media = list(&a[3]).iter().map(object).collect();
    message
}

fn perform(a: &Value, tx: &mut Transaction) -> Option<Value> {
    match text(&a[0]) {
        "add" => {
            tx.add_messages(vec![message(a)]);
        }
        "edit" => tx.update_message(message_id(&a[1]), |_| Some(message(a))),
        "store" => tx.store_media(&object(&json!([a[1], a[2]]))),
        "get" => return Some(tx.message(message_id(&a[1])).map_or(Value::Null, |message| fields(tx, &message))),
        "media" => {
            let media = tx.tables().history.media(media_id(long(&a[1])));
            return Some(media.map_or(Value::Null, |media| value(&media)));
        }
        "update" => {
            let media = (!a[2].is_null()).then(|| object(&json!([a[1], a[2]])));
            let updated = tx.update_media(media_id(long(&a[1])), media.as_ref());
            return Some(updated.iter().map(|index| index.id.id).collect());
        }
        "missing" => {
            let ids = list(&a[1]).iter().map(long);
            return Some(ids.filter(|id| !tx.tables().history.media.exists(media_id(*id))).collect());
        }
        "delete" => {
            let mut deleted = Vec::new();
            tx.delete_messages(&[message_id(&a[1])], |media| deleted.push(value(media)));
            return Some(json!(deleted));
        }
        name => crate::unsupported(&format!("references {name}")),
    }
    None
}

impl Probe {
    pub fn references(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if text(&op[1]) != "tx" {
            crate::unsupported(&format!("references {}", text(&op[1])));
        }
        self.postbox.transaction(|tx| op[2..].iter().filter_map(|action| perform(action, tx)).collect())
    }
}
