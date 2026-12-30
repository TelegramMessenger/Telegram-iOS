use postbox_core::host::{AttributeInfo, Object};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::{StoreMessage, StoredForward};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::rendered_message::Message;
use serde_json::{json, Value};

use crate::objects::{value, GAP_MEDIA, LAST_ATTACHMENT, LINKED_MEDIA, LINKS, PEER, REFERENCE, REPLY, TIME};
use crate::{int, list, long, media_links, message_checks, message_gaps, replay, text, Probe};

fn peer_id(value: &Value) -> Option<PeerId> {
    value.as_i64().map(PeerId::from_i64)
}

fn id(value: &Value) -> MessageId {
    MessageId { peer: PeerId::from_i64(long(&value[0])), namespace: int(&value[1]), id: int(&value[2]) }
}

fn ids(value: &Value) -> Vec<MessageId> {
    list(value).iter().map(id).collect()
}

fn fields(id: MessageId) -> Value {
    json!([id.peer.to_i64(), id.namespace, id.id])
}

fn index_fields(index: MessageIndex) -> Value {
    json!([index.id.peer.to_i64(), index.id.namespace, index.id.id, index.timestamp])
}

pub fn attribute(object: &[u8]) -> AttributeInfo {
    let fields = value(object);
    if GAP_MEDIA.is(object) {
        message_gaps::attribute_info()
    } else if LAST_ATTACHMENT.is(object) {
        message_checks::attribute_info(&fields)
    } else if LINKED_MEDIA.is(object) {
        media_links::attribute_info(&fields)
    } else if TIME.is(object) {
        AttributeInfo { timestamp: Some((long(&fields[0]) as u16, int(&fields[1]))), ..AttributeInfo::default() }
    } else if LINKS.is(object) {
        replay::linked(&fields)
    } else if REFERENCE.is(object) {
        let target = id(&fields);
        AttributeInfo { peers: vec![target.peer], messages: vec![target], ..AttributeInfo::default() }
    } else if REPLY.is(object) {
        let target = MessageId { peer: PeerId::from_i64(long(&fields[0])), namespace: 0, id: int(&fields[1]) };
        AttributeInfo { messages: vec![target], ..AttributeInfo::default() }
    } else {
        AttributeInfo::default()
    }
}

fn forward(value: &Value) -> Option<StoredForward> {
    let forward = value.as_array()?;
    Some(StoredForward {
        author: peer_id(&forward[0]),
        source: peer_id(&forward[1]),
        source_message: forward[2].as_array().map(|_| id(&forward[2])),
        date: int(&forward[3]),
        signature: forward[4].as_str().map(str::to_owned),
        psa_type: forward[5].as_str().map(str::to_owned),
        flags: int(&forward[6]),
    })
}

fn message(value: &Value) -> StoreMessage {
    let mut message = StoreMessage::new(id(&value["id"]), int(&value["time"]));
    let data = &mut message.data;
    data.unique_id = value["uid"].as_i64();
    data.grouping_key = value["album"].as_i64();
    data.thread = value["thread"].as_i64();
    data.flags = value["flags"].as_u64().unwrap_or(0) as u32;
    data.author = peer_id(&value["author"]);
    data.text = value["text"].as_str().unwrap_or("").to_owned();
    data.attributes = value["refs"].as_array().into_iter().flatten().map(|id| REFERENCE.object(id)).collect();
    data.forward = forward(&value["forward"]);
    message
}

fn peer(id: Option<PeerId>, peer: Option<&Object>) -> Option<i64> {
    peer.and(id).map(PeerId::to_i64)
}

fn forward_fields(message: &Message) -> Option<Value> {
    let forward = message.stored.forward.as_ref()?;
    Some(json!([
        peer(forward.author, message.forward_author.as_ref()),
        peer(forward.source, message.forward_source.as_ref()),
        forward.source_message.map(fields),
        forward.date,
        forward.signature,
        forward.psa_type,
        forward.flags
    ]))
}

fn snapshot(message: &Message) -> Value {
    let stored = &message.stored;
    json!([
        fields(message.id()),
        stored.index.timestamp,
        stored.text,
        peer(stored.author, message.author.as_ref()),
        stored.unique_id,
        stored.grouping_key,
        stored.flags,
        forward_fields(message)
    ])
}

fn references(message: &Message) -> Value {
    let peers: Vec<_> = message.peers.keys().map(|peer| peer.to_i64()).collect();
    let ids = |message: &Message| message.associated_ids.iter().copied().map(fields).collect::<Vec<_>>();
    let resolved = message.associated_messages.iter().map(|(id, resolved)| {
        json!([fields(*id), resolved.stored.text, ids(resolved), resolved.associated_messages.len()])
    });
    json!([peers, ids(message), resolved.collect::<Vec<_>>()])
}

fn copy(mut message: Message, a: &[Value]) -> Value {
    let stored = &mut message.stored;
    (stored.stable_id, stored.stable_version) = (int(&a[2]) as u32, int(&a[3]) as u32);
    stored.index = MessageIndex { id: id(&a[4]), timestamp: int(&a[6]) };
    stored.flags = int(&a[7]) as u32;
    stored.text = text(&a[5]).to_owned();
    (stored.author, stored.forward, stored.group_stable_id) = (None, None, None);
    stored.attributes.clear();
    message.associated_messages.clear();
    message.peers.clear();
    let stored = &message.stored;
    json!([
        stored.stable_id,
        stored.stable_version,
        snapshot(&message),
        stored.attributes.len(),
        message.associated_messages.len(),
        message.peers.len(),
        stored.group_stable_id.is_some()
    ])
}

fn perform(tx: &mut Transaction, a: &[Value]) -> Option<Value> {
    let rendered = |tx: &Transaction, value: &Value| tx.tables().message(id(value));
    match text(&a[0]) {
        "peers" => {
            for peer in list(&a[1]) {
                let fixture = PEER.object(&json!([peer, peer.to_string()]));
                tx.update_peer(PeerId::from_i64(long(peer)), |_| Some(fixture));
            }
            None
        }
        "add" => {
            let stored = tx.add_messages(list(&a[1]).iter().map(message).collect());
            Some(stored.iter().map(|(unique, id)| json!([unique, fields(*id)])).collect())
        }
        "edit" => {
            tx.update_message(id(&a[1]), |_| Some(message(&a[2])));
            None
        }
        "delete" => {
            tx.delete_messages(&ids(&a[1]), |_| {});
            None
        }
        "offset" => {
            tx.move_unsent_messages(id(&a[1]), &ids(&a[2]).into_iter().collect(), int(&a[3]));
            None
        }
        "pending" => Some(tx.unsent_and_failed_messages().into_iter().map(fields).collect()),
        "failed" => {
            let failed = tx.tables().history.failed.all().into_iter();
            Some(failed.filter(|id| id.peer.to_i64() == long(&a[1])).map(fields).collect())
        }
        "unique" => {
            let id = tx.tables().history.unique_ids.get(PeerId::from_i64(long(&a[1])), long(&a[2]));
            Some(json!(id.map(fields)))
        }
        "get" => Some(json!(rendered(tx, &a[1]).as_ref().map(snapshot))),
        "sameForward" => {
            let forward = |value| rendered(tx, value).as_ref().and_then(forward_fields);
            Some(json!(forward(&a[1]) == forward(&a[2])))
        }
        "groups" => {
            let ids = |group: Option<Vec<Message>>| {
                group.map(|group| group.iter().map(|message| message.id().id).collect::<Vec<_>>())
            };
            let (tables, id) = (tx.tables(), id(&a[1]));
            Some(json!([tables.message_group(id), tables.forwarded_group(id), tables.failed_group(id)].map(ids)))
        }
        "refs" => Some(json!(rendered(tx, &a[1]).as_ref().map(references))),
        "copy" => Some(json!(rendered(tx, &a[1]).map(|message| copy(message, a)))),
        "ordering" => {
            let index = |value: &Value| MessageIndex { id: id(value), timestamp: int(&value[3]) };
            let mut indices: Vec<_> = list(&a[1]).iter().map(index).collect();
            let mut ids: Vec<_> = indices.iter().map(|index| index.id).collect();
            ids.sort();
            indices.sort();
            let ids: Vec<_> = ids.into_iter().map(fields).collect();
            Some(json!([ids, indices.into_iter().map(index_fields).collect::<Vec<_>>()]))
        }
        "neighbors" => {
            let index = MessageIndex { id: id(&a[1]), timestamp: int(&a[2]) };
            let neighbors =
                [index.predecessor_in_peer(), index.successor_in_peer(), index.predecessor(), index.successor()];
            Some(json!(neighbors.map(index_fields)))
        }
        name => crate::unsupported(&format!("groups {name}")),
    }
}

impl Probe {
    pub fn groups(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        self.postbox.transaction(|tx| op[1..].iter().filter_map(|a| perform(tx, list(a))).collect())
    }
}
