use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::StoreMessage;
use postbox_core::message_views::{MessageGroupView, MessageView, MessagesView};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::rendered_message::Message;
use serde_json::{json, Value};

use crate::fixtures::media_id;
use crate::objects::{value, MEDIA};
use crate::{int, list, long, text, Probe};

fn message_id(value: &Value) -> MessageId {
    MessageId { peer: PeerId::from_i64(804), namespace: 0, id: int(value) }
}

fn fields(message: &Message) -> Value {
    let media: Vec<_> = message.media.iter().map(|media| value(media)).collect();
    json!([message.id().id, message.stored.text, media])
}

fn message(a: &Value) -> StoreMessage {
    let id = message_id(&a[1]);
    let mut message = StoreMessage::new(id, 200 + id.id);
    message.data.text = text(&a[2]).to_owned();
    message.data.grouping_key = a[4].as_i64();
    message.media = list(&a[3]).iter().map(|media| MEDIA.object(media)).collect();
    message
}

fn perform(a: &Value, tx: &mut Transaction) -> Option<Value> {
    match text(&a[0]) {
        "add" => {
            tx.add_messages(vec![message(a)]);
        }
        "edit" => tx.update_message(message_id(&a[1]), |_| Some(message(a))),
        "confirm" => {
            let mut confirmed = tx.message(message_id(&a[1])).map(|message| tx.tables().history.copy(&message))?;
            confirmed.id = Some(int(&a[2]));
            tx.update_message(message_id(&a[1]), |_| Some(confirmed));
        }
        "store" => tx.store_media(&MEDIA.object(&json!([a[1], a[2]]))),
        "get" => return Some(json!(tx.tables().message(message_id(&a[1])).as_ref().map(fields))),
        "media" => {
            let media = tx.tables().history.media(media_id(long(&a[1])));
            return Some(media.map_or(Value::Null, |media| value(&media)));
        }
        "update" => {
            let media = (!a[2].is_null()).then(|| MEDIA.object(&json!([a[1], a[2]])));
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
        if text(&op[1]) == "tx" {
            return self.postbox.transaction(|tx| op[2..].iter().filter_map(|action| perform(action, tx)).collect());
        }
        let ids: Vec<_> = list(&op[2]).iter().map(message_id).collect();
        let (view, samples) = match text(&op[1]) {
            "single" => self.sample(
                |tables| MessageView::new(tables, ids[0]),
                |view| json!(view.message().iter().copied().map(fields).collect::<Vec<_>>()),
            )?,
            "multiple" => self.sample(
                |tables| MessagesView::new(tables, ids.into_iter().collect()),
                |view| view.messages().values().map(fields).collect(),
            )?,
            "group" => self.sample(
                |tables| MessageGroupView::new(tables, ids[0]),
                |view| view.messages().iter().map(fields).collect(),
            )?,
            name => crate::unsupported(&format!("references {name}")),
        };
        let mut reads = vec![Value::Array(samples.take())];
        for actions in &op[3..] {
            self.postbox.transaction(|tx| {
                list(actions).iter().for_each(|action| drop(perform(action, tx)));
            })?;
            reads.push(Value::Array(samples.take()));
        }
        self.postbox.unwatch(view);
        Ok(reads)
    }
}
