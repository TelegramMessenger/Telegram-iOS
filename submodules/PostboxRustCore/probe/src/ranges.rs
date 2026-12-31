use std::collections::{BTreeMap, BTreeSet};

use postbox_core::history_holes::{HistoryPart, MessageNamespaces};
use postbox_core::history_pages::{MediaPage, Scan};
use postbox_core::holes::HolePlace;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::{StoreMessage, StoredForward};
use postbox_core::message_lists::Start;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::tag_summaries::TagSummaryKey;
use serde_json::{json, Value};

use crate::convert::ranges;
use crate::objects::TAG;
use crate::unread::flag;
use crate::{bytes, hex, int, list, long, text, unsupported, Probe};

const FORWARD_SOURCE: i64 = 89;

fn message(row: &Value, peer: PeerId, namespace: i32) -> StoreMessage {
    let mut message = StoreMessage::new(MessageId { peer, namespace, id: int(&row["id"]) }, int(&row["time"]));
    let id = |field: &str| row[field].as_i64().map(PeerId::from_i64);
    message.data.unique_id = row["uid"].as_i64();
    message.data.thread = row["thread"].as_i64();
    message.data.tags = row["tag"].as_u64().unwrap_or(0) as u32;
    message.data.author = id("author");
    message.data.text = "range".to_owned();
    message.data.attributes = row["custom"].as_array().into_iter().flatten().map(|tag| TAG.object(tag)).collect();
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

fn media(page: &MediaPage) -> Value {
    let mut by_peer: BTreeMap<String, BTreeSet<i64>> = BTreeMap::new();
    for (id, (_, messages)) in &page.media {
        for message in messages {
            by_peer.entry(message.peer.to_i64().to_string()).or_default().insert(id.id);
        }
    }
    let ids: Vec<_> = page.media.keys().map(|id| id.id).collect();
    let last = page.last.map(|index| index.id.id);
    let messages = |messages: &[MessageId]| messages.iter().map(|message| message.id).collect::<Vec<_>>();
    let messages: BTreeMap<_, _> = page.media.iter().map(|(id, (_, ids))| (id.id.to_string(), messages(ids))).collect();
    json!([by_peer, ids, last, messages, ids, last])
}

fn perform(tx: &mut Transaction, peer: PeerId, namespace: i32, a: &[Value]) -> Option<Value> {
    let author = || PeerId::from_i64(long(&a[1]));
    let place = || HolePlace::everywhere(peer, namespace, a[1].as_i64());
    let range = || int(&a[2])..=int(&a[3]);
    let index =
        |pair: &Value| MessageIndex { id: MessageId { peer, namespace, id: int(&pair[0]) }, timestamp: int(&pair[1]) };
    let history = &tx.tables().history;
    let tagged = |thread: &Value| history.list(peer, namespace, thread.as_i64(), Some(long(&a[1]) as u32));
    let from_newest = |batch| Scan { from_newest: true, batch, limit: long(&a[1]) as usize };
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
        "fetch" | "thread" => {
            let thread = a.get(5).and_then(Value::as_i64);
            let from = Start { index: Some(index(&a[1])), is_inclusive: flag(&a[2]) };
            let to = Start { index: Some(index(&a[3])), is_inclusive: thread.is_some() };
            let messages =
                history.between(&history.list(peer, namespace, thread, None), from, to, long(&a[4]) as usize);
            return Some(messages.iter().map(|message| message.index.id.id).collect());
        }
        "scan" => {
            let mut ids = Vec::new();
            history.scan(&tagged(&a[2]), Scan { from_newest: false, batch: 10, limit: usize::MAX }, |message| {
                ids.push(message.index.id.id);
                flag(&a[3])
            });
            return Some(json!(ids));
        }
        "top" => {
            let mut ids = Vec::new();
            history.scan(&history.lists.history(peer, namespace), from_newest(10), |message| {
                ids.push(message.index.id.id);
                flag(&a[2])
            });
            return Some(json!(ids));
        }
        "attributes" => {
            let mut rows = Vec::new();
            history.scan(&history.lists.history(peer, namespace), from_newest(32), |message| {
                rows.push(json!([
                    message.index.id.id,
                    message.custom_tags.iter().map(|tag| hex(tag)).collect::<Vec<_>>()
                ]));
                flag(&a[2])
            });
            return Some(Value::Array(rows));
        }
        "reindex" => tx.index_custom_tag(peer, a[1].as_i64(), &bytes(&a[2])),
        "summary" => {
            let (thread, tag) = (a[1].as_i64(), long(&a[2]) as u32);
            let key = TagSummaryKey { peer, namespace, tag, thread, custom_tag: Some(bytes(&a[3])) };
            return Some(json!(tx.tag_summary(&key).map(|summary| summary.count)));
        }
        "first" => {
            let found = history.latest_in_time(&tagged(&Value::Null), (int(&a[2]), int(&a[3])));
            return Some(json!(found.map(|message| message.index.id.id)));
        }
        "pick" => {
            let ignored: Vec<_> = list(&a[2]).iter().map(|id| MessageId { peer, namespace, id: int(id) }).collect();
            let found =
                history.random_message(&tagged(&Value::Null), &ignored, |count| std::process::id() as usize % count);
            return Some(json!(found.map(|index| index.id.id)));
        }
        "media" => {
            let bound = |bound: &Value| bound.is_array().then(|| index(bound));
            return Some(media(&history.media_page(bound(&a[1]), bound(&a[2]), long(&a[3]) as usize)));
        }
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
