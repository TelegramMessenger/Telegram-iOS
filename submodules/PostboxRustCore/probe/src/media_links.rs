use postbox_core::host::{AttributeInfo, MediaInfo, Object};
use postbox_core::ids::{MediaId, MessageId, PeerId};
use postbox_core::message::{flags, StoreMessage, StoredForward};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::rendered_message::Message;
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::objects::{value, LINKED_MEDIA, PEER, TAG};
use crate::{hex, int, list, long, text, unsupported, Probe};

const CHAT: i64 = 6620;
const AUTHOR: i64 = 101;
const SOURCE: i64 = 102;

fn linked(fields: &Value) -> Vec<MediaId> {
    list(&fields[1]).iter().map(long).map(media_id).collect()
}

fn media_id(id: i64) -> MediaId {
    MediaId { namespace: 46, id }
}

pub fn media_info(fields: &Value) -> MediaInfo {
    MediaInfo { id: Some(media_id(long(&fields[0]))), media: linked(fields), ..MediaInfo::default() }
}

pub fn attribute_info(fields: &Value) -> AttributeInfo {
    AttributeInfo { media: linked(fields), ..AttributeInfo::default() }
}

fn id(value: &Value) -> MessageId {
    MessageId { peer: PeerId::from_i64(CHAT), namespace: 0, id: int(value) }
}

fn number(media: &Object) -> Value {
    value(media)[0].clone()
}

fn numbers(media: &[Object]) -> Value {
    media.iter().map(number).collect()
}

fn message(a: &[Value]) -> StoreMessage {
    let (id, options) = (id(&a[1]), &a[2]);
    let mut message = text_message(id, id.id * 10, &format!("m{}", id.id));
    let links = options.get("refs").cloned().unwrap_or(json!([]));
    let data = &mut message.data;
    data.flags = if options["pending"] == true { flags::UNSENT } else { 0 };
    data.grouping_key = options["group"].as_i64();
    if options["forward"] == true {
        data.unique_id = Some(5000 + i64::from(id.id));
        data.thread = Some(31);
        data.global_tags = 1;
        data.local_tags = 2;
        data.author = Some(PeerId::from_i64(AUTHOR));
        data.attributes.push(TAG.object(&json!("b00b")));
        data.forward = Some(StoredForward {
            author: Some(PeerId::from_i64(AUTHOR)),
            source: Some(PeerId::from_i64(SOURCE)),
            source_message: Some(MessageId { peer: PeerId::from_i64(SOURCE), namespace: 0, id: 88 }),
            date: 54,
            signature: Some("é".to_owned()),
            psa_type: Some("notice".to_owned()),
            flags: 0,
        });
    }
    data.attributes.extend(options.get("attrs").map(|links| LINKED_MEDIA.object(&json!([0, links]))));
    let media = options["media"].as_array().into_iter().flatten();
    message.media = media.map(|id| LINKED_MEDIA.object(&json!([id, links]))).collect();
    message
}

fn short_fields(message: &Message) -> Value {
    let links: Value = message.associated_media.values().map(number).collect();
    json!([message.stored.index.timestamp, numbers(&message.media), links])
}

fn fields(message: &Message) -> Value {
    let stored = &message.stored;
    let author = |peer: &Option<Object>| peer.as_ref().map(|peer| value(peer)[0].clone());
    let forward = stored.forward.as_ref().map(|forward| {
        json!([
            author(&message.forward_author),
            author(&message.forward_source),
            forward.source_message.map(|id| id.id),
            forward.date,
            forward.signature,
            forward.psa_type
        ])
    });
    json!([
        stored.text,
        stored.index.timestamp,
        stored.unique_id,
        stored.thread,
        stored.grouping_key,
        stored.global_tags,
        stored.local_tags,
        stored.custom_tags.iter().map(|tag| hex(tag)).collect::<Vec<_>>(),
        forward,
        numbers(&message.media)
    ])
}

fn perform(tx: &mut Transaction, a: &[Value]) -> Option<Value> {
    match text(&a[0]) {
        "put" => {
            for (peer, title) in [(AUTHOR, "author"), (SOURCE, "source")] {
                let object = PEER.object(&json!([peer, title, null, null, false, false]));
                tx.update_peer(PeerId::from_i64(peer), |_| Some(object));
            }
            tx.add_messages(vec![message(a)]);
        }
        "store" => list(&a[1]).iter().for_each(|id| tx.store_media(&LINKED_MEDIA.object(&json!([id, []])))),
        "move" => tx.move_unsent_messages(id(&a[1]), &Default::default(), int(&a[2])),
        "regroup" => tx.set_grouping_key(&list(&a[1]).iter().map(id).collect::<Vec<_>>(), long(&a[2])),
        "delete" => {
            let mut removed = Vec::new();
            let ids = int(&a[1])..=int(&a[2]);
            tx.delete_message_range(PeerId::from_i64(CHAT), 0, &ids, |media| removed.push(number(media)));
            return Some(json!(removed));
        }
        name @ ("read" | "rich") => {
            let fields = if name == "read" { short_fields } else { fields };
            return Some(json!(tx.tables().message(id(&a[1])).as_ref().map(fields)));
        }
        name => unsupported(&format!("tableextra {name}")),
    }
    None
}

impl Probe {
    pub fn media_links(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        self.postbox.transaction(|tx| op[1..].iter().filter_map(|a| perform(tx, list(a))).collect())
    }
}
