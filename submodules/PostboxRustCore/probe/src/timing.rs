use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::peer_views::PeerTimeoutView;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::time_attributes::TimeAttributesView;
use serde_json::{json, Value};

use crate::fixtures::{object, value};
use crate::{int, list, long, text, unsupported, Probe, Watch};

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(text(value).parse().expect("a peer id"))
}

fn id(value: &Value) -> MessageId {
    MessageId { peer: peer(&value[0]), namespace: int(&value[1]), id: int(&value[2]) }
}

fn ids(value: &Value) -> impl Iterator<Item = MessageId> + '_ {
    list(value).iter().map(id)
}

fn fields(id: MessageId) -> Value {
    json!([id.peer.to_i64().to_string(), id.namespace, id.id])
}

fn message(a: &[Value]) -> StoreMessage {
    let mut message = StoreMessage::new(id(&a[1]), int(&a[2]));
    message.data.text = text(&a[3]).to_owned();
    message.data.flags = match text(&a[4]) {
        "pending" => flags::UNSENT | flags::SENDING,
        "failed" => flags::FAILED,
        _ => 0,
    };
    message.data.attributes = list(&a[5]).iter().map(|time| object(&json!({ "time": time }))).collect();
    message.data.author = a[6].is_string().then(|| peer(&a[6]));
    message
}

fn message_fields(tx: &Transaction, id: MessageId) -> Value {
    let Some(message) = tx.message(id) else { return Value::Null };
    let has = |flag| message.flags & flag != 0;
    json!([message.index.timestamp, message.text, has(flags::UNSENT), has(flags::SENDING), has(flags::FAILED)])
}

fn perform(tx: &mut Transaction, a: &[Value]) -> Option<Value> {
    match text(&a[0]) {
        "add" => {
            tx.add_messages(vec![message(a)]);
        }
        "edit" => tx.update_message(id(a.get(7).unwrap_or(&a[1])), |_| Some(message(a))),
        "delete" => tx.delete_messages(&a[1..].iter().map(id).collect::<Vec<_>>(), |_| {}),
        "clear-attribute" => tx.clear_time_attribute(id(&a[1]), long(&a[2]) as u16),
        "set-peer" => {
            let fixture = object(&json!([peer(&a[1]).to_i64(), "timing", null, null, false, null, false, a[2]]));
            tx.update_peer(peer(&a[1]), |_| Some(fixture));
        }
        "get-peer" => {
            let peer = tx.tables().peers.peers.get(peer(&a[1]));
            return Some(peer.map_or(Value::Null, |peer| value(&peer)[7].take()));
        }
        "clear-peer" => tx.remove_peer_timeout(peer(&a[1]), long(&a[2]) as u32),
        "offset-pending" => tx.move_unsent_messages(id(&a[1]), &ids(&a[2]).collect(), int(&a[3])),
        "deleted" => return Some(json!(tx.was_message_deleted_recently(id(&a[1])))),
        "message" => return Some(message_fields(tx, id(&a[1]))),
        "outbox" => return Some(tx.unsent_and_failed_messages().into_iter().map(fields).collect()),
        "failed-group" => {
            let group = tx.tables().history.failed_group(id(&a[1]), 0);
            return Some(
                group.map_or(Value::Null, |group| group.iter().map(|message| fields(message.index.id)).collect()),
            );
        }
        name => unsupported(&format!("timing {name}")),
    }
    None
}

impl Probe {
    fn watch_time(&mut self, source: &[Value]) -> Result<Watch, Error> {
        let (id, samples) = match text(&source[0]) {
            "attribute" => {
                let tag = long(&source[1]) as u16;
                self.sample(
                    |tables| TimeAttributesView::new(&tables.history.time_attributes, tag),
                    |view| {
                        view.first().map_or(Value::Null, |first| {
                            json!([
                                first.id.peer.to_i64().to_string(),
                                first.id.namespace,
                                first.id.id,
                                first.timestamp
                            ])
                        })
                    },
                )?
            }
            _ => self.sample(PeerTimeoutView::new, |view| {
                view.earliest().map_or(Value::Null, |(peer, time)| json!([peer.to_i64().to_string(), time]))
            })?,
        };
        Ok(Watch { id: Some(id), samples })
    }

    fn unwatch_time(&mut self, name: &str) {
        if let Some(id) = self.timing.remove(name).and_then(|watch| watch.id) {
            self.postbox.unwatch(id);
        }
    }

    pub fn timing(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => {
                self.postbox.transaction(|tx| op[2..].iter().filter_map(|action| perform(tx, list(action))).collect())
            }
            "snapshot" => {
                let watch = self.watch_time(&op[2..])?;
                watch.id.into_iter().for_each(|id| self.postbox.unwatch(id));
                Ok(watch.samples.take())
            }
            "watch" => {
                let name = text(&op[2]);
                self.unwatch_time(name);
                let watch = self.watch_time(&op[3..])?;
                let samples = watch.samples.take();
                self.timing.insert(name.to_owned(), watch);
                Ok(samples)
            }
            "drain" => Ok(op[2..].iter().map(|name| Value::Array(self.timing[text(name)].samples.take())).collect()),
            "unwatch" => {
                op[2..].iter().for_each(|name| self.unwatch_time(text(name)));
                Ok(Vec::new())
            }
            name => unsupported(&format!("timing {name}")),
        }
    }
}
