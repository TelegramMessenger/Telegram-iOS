use std::collections::BTreeSet;

use postbox_core::history_holes::{HistoryPart, MessageNamespaces};
use postbox_core::holes::HolePlace;
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::{StoreMessage, StoredForward};
use postbox_core::postbox::{Error, Transaction};
use serde_json::{json, Value};

use crate::convert::ranges;
use crate::{int, list, long, text, unsupported, Probe};

const FORWARD_SOURCE: i64 = 89;

fn message(row: &Value, peer: PeerId, namespace: i32) -> StoreMessage {
    let mut message = StoreMessage::new(MessageId { peer, namespace, id: int(&row["id"]) }, int(&row["time"]));
    let id = |field: &str| row[field].as_i64().map(PeerId::from_i64);
    message.data.unique_id = row["uid"].as_i64();
    message.data.thread = row["thread"].as_i64();
    message.data.tags = row["tag"].as_u64().unwrap_or(0) as u32;
    message.data.author = id("author");
    message.data.text = "range".to_owned();
    message.data.attributes = row["custom"].as_array().into_iter().flatten().map(crate::fixtures::object).collect();
    message.data.forward = id("forward").map(|author| StoredForward {
        author: Some(author),
        source: Some(PeerId::from_i64(FORWARD_SOURCE)),
        source_message: Some(MessageId { peer, namespace, id: 33 }),
        date: 10,
        signature: None,
        psa_type: None,
        flags: 0,
    });
    message
}

fn perform(tx: &mut Transaction, peer: PeerId, namespace: i32, a: &[Value]) -> Option<Value> {
    let author = || PeerId::from_i64(long(&a[1]));
    let place = || HolePlace::everywhere(peer, namespace, a[1].as_i64());
    let range = || int(&a[2])..=int(&a[3]);
    match text(&a[0]) {
        "store" => {
            tx.add_messages(list(&a[1]).iter().map(|row| message(row, peer, namespace)).collect());
        }
        "all" => {
            let mut ids: Vec<_> = tx.tables().history.all(peer).into_iter().map(|index| index.id).collect();
            ids.retain(|id| a[1].as_i64().is_none_or(|namespace| i64::from(id.namespace) == namespace));
            ids.truncate(long(&a[2]) as usize);
            return Some(ids.iter().map(|id| json!([id.namespace, id.id])).collect());
        }
        "deleteAuthor" => tx.delete_messages_from((peer, namespace), author(), |_| {}),
        "deleteForward" => tx.delete_messages_forwarded_from((peer, namespace), author(), |_| {}),
        "recent" => {
            let is_recent = |id| tx.was_message_deleted_recently(MessageId { peer, namespace, id: int(id) });
            return Some(list(&a[1]).iter().map(is_recent).collect());
        }
        "clear" => {
            let namespaces = match text(&a[4]) {
                "just" => MessageNamespaces::Only(BTreeSet::from([namespace])),
                "except" => MessageNamespaces::Except(BTreeSet::from([namespace])),
                _ => MessageNamespaces::All,
            };
            let timestamps = a[2].as_i64().map(|_| (int(&a[2]), int(&a[3])));
            tx.clear_history(&HistoryPart { peer, thread: a[1].as_i64(), timestamps, namespaces }, |_| {});
        }
        "close" => tx.close_history_range(&place(), &range()),
        "holes" => return Some(ranges(&tx.holes(&place(), &range()))),
        name => unsupported(&format!("ranges {name}")),
    }
    None
}

impl Probe {
    pub fn ranges(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let peer = PeerId { namespace: int(&op[1]), id: long(&op[2]) };
        self.postbox.transaction(|tx| {
            op[4..].iter().filter_map(|action| perform(tx, peer, int(&op[3]), list(action))).collect()
        })
    }
}
