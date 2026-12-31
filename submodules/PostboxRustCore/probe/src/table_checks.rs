use std::collections::BTreeSet;

use postbox_core::ids::{MediaId, MessageId, MessageIndex, PeerId};
use postbox_core::media::MediaRow;
use postbox_core::message::StoreMessage;
use postbox_core::message_tags::{GlobalTagEntry, GlobalTagOperation};
use postbox_core::postbox::{Changes, Error, Postbox, Tables};
use postbox_core::read_states::ReadSync;
use postbox_core::view::View;
use serde_json::{json, Value};

use crate::fixtures::media_id;
use crate::history_checks::{message, user};
use crate::objects::{value, MEDIA};
use crate::{sample, unsupported};

const CHAT: PeerId = PeerId { namespace: 0, id: 300 };
const CHANNEL: PeerId = PeerId { namespace: 1, id: 9_876_543_210 };
const CALLS: u32 = 1;
const MISSED: u32 = 2;
const SHARED: i64 = 555;

fn id(id: i32) -> MessageId {
    MessageId { peer: CHAT, namespace: 0, id }
}

#[derive(Default)]
struct GlobalTagLog(Vec<Value>);

impl View for GlobalTagLog {
    fn replay(&mut self, _tables: &Tables, changes: &Changes) -> bool {
        self.0 = changes.messages.global_tags.iter().map(operation_row).collect();
        true
    }
}

fn operation_row(operation: &GlobalTagOperation) -> Value {
    match operation {
        GlobalTagOperation::Remove(rows) => {
            let row = |(tag, index): &(u32, MessageIndex)| (*tag, index.id.id, index.timestamp);
            json!(["remove", rows.iter().map(row).collect::<Vec<_>>()])
        }
        GlobalTagOperation::InsertMessage(tag, message) => {
            json!(["insert", tag, message.index.timestamp, message.text])
        }
        GlobalTagOperation::InsertHole(tag, hole) => json!(["hole", tag, hole.timestamp]),
        GlobalTagOperation::UpdateTimestamp(tag, index, timestamp) => {
            json!(["updateTimestamp", tag, index.id.id, timestamp])
        }
    }
}

fn named<'a>(operations: &'a [Value], name: &'a str) -> impl Iterator<Item = &'a Value> {
    operations.iter().filter(move |operation| operation[0] == name)
}

fn removed(operations: &[Value], field: impl Fn(&Value) -> Value) -> Value {
    named(operations, "remove").flat_map(|operation| operation[1].as_array().into_iter().flatten()).map(field).collect()
}

fn inserted(operations: &[Value], field: usize) -> Value {
    let mut values: Vec<_> = named(operations, "insert").map(|operation| operation[field].clone()).collect();
    values.sort_by_key(Value::to_string);
    values.dedup();
    Value::Array(values)
}

fn global_tags(mut postbox: Postbox, name: &str) -> Result<Vec<Value>, Error> {
    const NAMES: [&str; 7] = [
        "edit-in-place",
        "readd-changed",
        "drop-all",
        "update-untagged",
        "change-timestamp",
        "edit-new-timestamp",
        "move-below-hole",
    ];
    let number = NAMES.iter().zip(1..).find(|(other, _)| **other == name).map(|(_, number)| number);
    let number: i32 = number.unwrap_or_else(|| unsupported(&format!("global-tags-{name}")));
    let call = |timestamp: i32, text: &str, tags: u32| {
        let mut message = message(CHAT, number, timestamp, text);
        message.data.global_tags = tags;
        message
    };
    postbox.transaction(|tx| {
        for tag in [CALLS, MISSED] {
            let table = &tx.tables().history.global_tags;
            table.prepare(tag);
            table.remove(tag, MessageIndex::HIGHEST);
            table.add_hole(tag, MessageIndex::LOWEST);
        }
    })?;
    let (_, samples) = sample(&mut postbox, |_| GlobalTagLog::default(), |log| json!(log.0))?;
    let (text, tags) = if name == "update-untagged" { ("hello", 0) } else { ("call", CALLS) };
    postbox.transaction(|tx| tx.add_messages(vec![call(1000 + number, text, tags)]))?;
    let added = samples.take().pop().unwrap_or_default();
    let mut edit = |message: StoreMessage| postbox.transaction(|tx| tx.update_message(id(number), |_| Some(message)));
    match name {
        "edit-in-place" => edit(call(1000 + number, "missed call", CALLS | MISSED))?,
        "edit-new-timestamp" => edit(call(5000, "missed call", CALLS | MISSED))?,
        "drop-all" => edit(call(1000 + number, "not a call", 0))?,
        "update-untagged" => edit(call(1000 + number, "hello again", 0))?,
        "readd-changed" => {
            postbox.transaction(|tx| tx.add_messages(vec![call(1000 + number, "call", CALLS | MISSED)]))?;
        }
        "change-timestamp" => postbox.transaction(|tx| tx.update_message_timestamp(id(number), 5000))?,
        "move-below-hole" => {
            let hole = MessageIndex { id: id(0), timestamp: 500 };
            postbox.transaction(|tx| tx.tables().history.global_tags.add_hole(CALLS, hole))?;
            postbox.transaction(|tx| tx.update_message_timestamp(id(number), 400))?;
        }
        _ => unreachable!("a listed name"),
    }
    let operations = samples.take().pop().unwrap_or_default();
    let operations = operations.as_array().map_or(&[][..], Vec::as_slice);
    let indices = |tag: u32| {
        move |tables: &Tables| {
            let entries = tables.history.global_tags.later(tag, None, 1000).into_iter();
            let messages = entries.filter_map(|entry| match entry {
                GlobalTagEntry::Message(index) => Some((index.id.id, index.timestamp)),
                GlobalTagEntry::Hole(_) => None,
            });
            messages.collect::<Vec<_>>()
        }
    };
    let (calls, missed) = (postbox.read(indices(CALLS))?, postbox.read(indices(MISSED))?);
    let ids = |rows: &[(i32, i32)]| json!(rows.iter().map(|row| row.0).collect::<Vec<_>>());
    let times = json!(calls.iter().map(|row| row.1).collect::<Vec<_>>());
    let starts_with_remove = || json!(operations.first().is_some_and(|first| first[0] == "remove"));
    let (removed_id, removed_time) = (|row: &Value| row[1].clone(), |row: &Value| row[2].clone());
    Ok(match name {
        "edit-in-place" => vec![
            inserted(added.as_array().map_or(&[], Vec::as_slice), 1),
            starts_with_remove(),
            removed(operations, |row| json!([row[0], row[1]])),
            inserted(operations, 1),
            inserted(operations, 3),
            ids(&calls),
            ids(&missed),
        ],
        "readd-changed" => vec![starts_with_remove(), removed(operations, removed_id), inserted(operations, 1)],
        "drop-all" => {
            vec![removed(operations, removed_id), json!(named(operations, "insert").count()), json!(calls.len())]
        }
        "edit-new-timestamp" => {
            vec![starts_with_remove(), removed(operations, removed_time), inserted(operations, 2), times]
        }
        "change-timestamp" => {
            vec![json!(operations.len()), operations.first().cloned().unwrap_or_default(), times]
        }
        "move-below-hole" => vec![
            json!(operations.len()),
            removed(operations, removed_time),
            json!(named(operations, "insert").count()),
            json!(calls.len()),
        ],
        _ => vec![json!(operations.len())],
    })
}

struct Media {
    postbox: Postbox,
    peer: PeerId,
}

impl Media {
    fn id(&self, id: i32) -> MessageId {
        MessageId { peer: self.peer, namespace: 0, id }
    }

    fn put(&mut self, id: i32, media: &[(Option<i64>, &str)]) -> Result<(), Error> {
        let message = with_media(self.peer, id, media);
        self.postbox.transaction(|tx| tx.add_messages(vec![message])).map(drop)
    }

    fn edit(&mut self, number: i32, media: &[(Option<i64>, &str)]) -> Result<(), Error> {
        let (id, message) = (self.id(number), with_media(self.peer, number, media));
        self.postbox.transaction(|tx| tx.update_message(id, |_| Some(message)))
    }

    fn remove(&mut self, ids: &[i32]) -> Result<(), Error> {
        let ids: Vec<_> = ids.iter().copied().map(|id| self.id(id)).collect();
        self.postbox.transaction(|tx| tx.delete_messages(&ids, |_| {}))
    }

    fn row(&mut self, media: i64) -> Result<Value, Error> {
        let id: MediaId = media_id(media);
        self.postbox.read(|tables| match tables.history.media.get(id) {
            Some(MediaRow::Shared { references, .. }) => json!(references),
            Some(MediaRow::Embedded(MessageIndex { id, .. })) => {
                json!(format!("ref:{}:{}:{}", id.peer.id, id.namespace, id.id))
            }
            None => Value::Null,
        })
    }

    fn labels(&mut self, number: i32) -> Result<Value, Error> {
        let id = self.id(number);
        self.postbox.read(|tables| {
            let media = tables.message(id).map(|message| message.media).unwrap_or_default();
            media.iter().map(|media| value(media)[1].clone()).collect()
        })
    }

    fn embedded(&mut self, number: i32) -> Result<Value, Error> {
        let id = self.id(number);
        self.postbox.read(|tables| json!(tables.history.message(id).map(|message| message.embedded_media.len())))
    }
}

fn with_media(peer: PeerId, id: i32, media: &[(Option<i64>, &str)]) -> StoreMessage {
    let mut message = message(peer, id, 1000 + id, "");
    message.media = media.iter().map(|media| MEDIA.object(&json!(media))).collect();
    message
}

fn references(postbox: Postbox, name: &str) -> Result<Vec<Value>, Error> {
    const STICKER: (Option<i64>, &str) = (Some(SHARED), "sticker");
    const PHOTO: (Option<i64>, &str) = (Some(777), "photo");
    let mut media = Media { postbox, peer: user(100) };
    match name {
        "readd-embedded" => {
            media.put(3, &[PHOTO])?;
            media.put(3, &[PHOTO])?;
            let before = media.row(777)?;
            media.remove(&[3])?;
            return Ok(vec![before, media.row(777)?]);
        }
        "promote-embedded" => {
            media.put(4, &[PHOTO])?;
            media.put(5, &[PHOTO])?;
            let before = media.row(777)?;
            media.remove(&[4])?;
            return Ok(vec![before, media.row(777)?]);
        }
        _ => {}
    }
    media.put(1, &[STICKER])?;
    media.put(2, &[STICKER])?;
    let mut reads = vec![media.row(SHARED)?];
    match name {
        "readd-unchanged" => media.put(1, &[STICKER])?,
        "edit-in-place" => media.edit(1, &[STICKER])?,
        "freed-all-gone" => {
            media.put(1, &[STICKER])?;
            media.edit(2, &[STICKER])?;
            media.remove(&[1, 2])?;
        }
        "multiplicity" => {
            media.put(1, &[STICKER, STICKER])?;
            reads.push(media.row(SHARED)?);
            media.put(1, &[STICKER])?;
            reads.push(media.row(SHARED)?);
            media.put(1, &[STICKER, STICKER])?;
            media.remove(&[1])?;
        }
        "change-timestamp" => {
            let id = media.id(1);
            media.postbox.transaction(|tx| tx.update_message_timestamp(id, 5000))?;
            reads.push(media.row(SHARED)?);
            media.remove(&[1])?;
        }
        "replace-media" => {
            media.edit(1, &[PHOTO])?;
            reads.push(media.row(SHARED)?);
            reads.push(media.row(777)?);
            return Ok(reads);
        }
        name => unsupported(&format!("media-ref-{name}")),
    }
    reads.push(media.row(SHARED)?);
    Ok(reads)
}

fn shared_later(postbox: Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let mut media = Media { postbox, peer: user(500) };
    let shared = (Some(SHARED), "shared");
    let first: &[_] = match name {
        "last" => &[(None, "first"), (None, "second"), shared],
        "first" => &[shared, (None, "after")],
        "middle" => &[(None, "before"), shared, (Some(778), "other")],
        "only" => &[shared],
        name => unsupported(&format!("unembed-{name}")),
    };
    media.put(1, first)?;
    let before = media.labels(1)?;
    media.put(2, &[shared])?;
    let (labels, references) = (media.labels(1)?, media.row(SHARED)?);
    Ok(match name {
        "middle" => vec![labels, references, media.row(778)?],
        "only" => vec![labels, media.labels(2)?, references, media.embedded(1)?, media.embedded(2)?],
        _ => vec![before, labels, media.labels(2)?, references],
    })
}

fn failed_messages(mut postbox: Postbox) -> Result<Vec<Value>, Error> {
    let channel = |namespace, id| MessageId { peer: CHANNEL, namespace, id };
    postbox.transaction(|tx| {
        let failed = &tx.tables().history.failed;
        (1..=150).for_each(|id| failed.add(MessageId { peer: user(123_456), namespace: 1, id }));
        [channel(1, 7), channel(3, 9), channel(1, 8)].into_iter().for_each(|id| failed.add(id));
        failed.remove(channel(1, 8));
    })?;
    let ids: BTreeSet<_> = postbox.read(|tables| tables.history.failed_ids())?;
    Ok(ids.iter().map(|id| json!([id.peer.namespace, id.peer.id, id.namespace, id.id])).collect())
}

fn read_queue(mut postbox: Postbox) -> Result<Vec<Value>, Error> {
    let peers = [user(123_456), CHANNEL, PeerId { namespace: 3, id: -42 }];
    postbox.transaction(|tx| {
        let push = |then_validate| ReadSync::Push { states: None, then_validate };
        for (peer, sync) in peers.into_iter().zip([ReadSync::Validate, push(true), push(false)]) {
            tx.set_read_sync(peer, Some(sync));
        }
    })?;
    postbox.clear_memory_caches();
    let queue = postbox.read(|tables| tables.history.read_sync.all(&tables.history.read_states))?;
    let name = |peer| match queue.get(peer) {
        None => Value::Null,
        Some(ReadSync::Validate) => json!("validate"),
        Some(ReadSync::Push { states, then_validate }) => {
            json!(format!("push:{}:{then_validate}", if states.is_none() { "nil" } else { "some" }))
        }
    };
    let mut reads = vec![json!(queue.len())];
    reads.extend(peers.iter().map(name));
    Ok(reads)
}

pub fn run(postbox: Postbox, name: &str) -> Result<Vec<Value>, Error> {
    match name {
        "failed-table-get-all" => failed_messages(postbox),
        "sync-read-state-fresh-table" => read_queue(postbox),
        name => {
            if let Some(name) = name.strip_prefix("global-tags-") {
                global_tags(postbox, name)
            } else if let Some(name) = name.strip_prefix("media-ref-") {
                references(postbox, name)
            } else if let Some(name) = name.strip_prefix("unembed-") {
                shared_later(postbox, name)
            } else {
                unsupported(&format!("p2histd {name}"))
            }
        }
    }
}
