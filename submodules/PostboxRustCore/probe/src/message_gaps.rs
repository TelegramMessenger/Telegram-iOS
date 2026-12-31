use std::collections::BTreeSet;

use postbox_core::history_input::{HistoryInput, HistoryLocation, Namespaces};
use postbox_core::holes::HoleSpace;
use postbox_core::host::{AttributeInfo, MediaInfo};
use postbox_core::ids::{MediaId, MessageId, MessageIndex, PeerId};
use postbox_core::media::MediaRow;
use postbox_core::message::{StoreMessage, StoredMessage};
use postbox_core::message_lists::Start;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::stories::StoryId;
use serde_json::{json, Value};

use crate::fixtures::{media, text_message};
use crate::objects::{GAP_MEDIA, PEER, TAG};
use crate::{bytes, hex, int, list, long, text, unsupported, Probe};

const LINKED: [i64; 2] = [31, 32];
const MEDIA_IDS: std::ops::RangeInclusive<i64> = 17..=28;

fn media_id(id: i64) -> MediaId {
    MediaId { namespace: 17, id }
}

fn linked(id: i64, story: i32) -> (Vec<PeerId>, Vec<StoryId>) {
    let peer = PeerId::from_i64(id);
    (vec![peer], vec![StoryId { peer, id: story }])
}

pub fn media_info(number: &Value) -> MediaInfo {
    let (peers, stories) = linked(LINKED[0], 1);
    MediaInfo {
        id: number.as_i64().map(media_id),
        peers,
        stories,
        indexable_text: number.as_i64().map(|number| format!("attachment{number}")),
        ..MediaInfo::default()
    }
}

pub fn attribute_info() -> AttributeInfo {
    let (peers, stories) = linked(LINKED[1], 2);
    AttributeInfo { peers, stories, ..AttributeInfo::default() }
}

fn message(id: MessageId, options: &Value) -> StoreMessage {
    let timestamp = options.get("time").map_or(id.id * 10, int);
    let mut message = text_message(id, timestamp, options["text"].as_str().unwrap_or("gap"));
    message.data.flags = options.get("flags").map_or(0, int) as u32;
    message.data.tags = options.get("tag").map_or(0, int) as u32;
    message.data.thread = options["thread"].as_i64();
    message.data.grouping_key = options["group"].as_i64();
    message.data.author = options["author"].as_i64().map(PeerId::from_i64);
    message.data.attributes.extend(options.get("custom").map(|tag| TAG.object(tag)));
    message.data.attributes.extend(options.get("links").map(|_| GAP_MEDIA.object(&Value::Null)));
    message.media = options["media"].as_array().into_iter().flatten().map(|id| GAP_MEDIA.object(id)).collect();
    message
}

fn input(peer: PeerId, a: &[Value]) -> HistoryInput {
    let tag = a[0].as_u64().map(|tag| tag as u32);
    HistoryInput {
        location: HistoryLocation::Chat { peer, thread: a[2].as_i64() },
        space: match a[1].as_str() {
            Some(_) => HoleSpace::Custom(bytes(&a[1]), tag),
            None => HoleSpace::tag(tag),
        },
        namespaces: Namespaces::All,
        completes_groups: false,
        has_positions: false,
        ignored_timestamps: None,
        ignored_ids: Default::default(),
    }
}

fn perform(a: &Value, peer: PeerId, tx: &mut Transaction) -> Option<Value> {
    let message_id = |id| MessageId { peer, namespace: 0, id };
    let id = |place: usize| message_id(int(&a[place]));
    let index = |place: usize| MessageIndex { id: id(place), timestamp: int(&a[place]) * 10 };
    let ids = |messages: Vec<StoredMessage>| -> Value { messages.iter().map(|message| message.index.id.id).collect() };
    let history = &tx.tables().history;
    Some(match text(&a[0]) {
        "put" => {
            for id in list(&a[1]) {
                tx.add_messages(vec![message(message_id(int(id)), &a[2])]);
            }
            return None;
        }
        "rewrite" => {
            tx.update_message(id(1), |_| Some(message(id(2), &a[3])));
            return None;
        }
        "delete" => {
            let ids: Vec<_> = list(&a[1]).iter().map(|id| message_id(int(id))).collect();
            tx.delete_messages(&ids, |_| ());
            return None;
        }
        "debug" => {
            let stored = history.index.in_range(peer, 0, &(1..=i32::MAX - 1), false, 0);
            stored.iter().map(|index| json!([index.id.id, index.timestamp])).collect()
        }
        "neighbors" => {
            let earlier = history.index.in_range(peer, 0, &(1..=int(&a[1]) - 1), true, long(&a[2]));
            let earlier: Vec<_> = earlier.iter().map(|index| index.id.id).collect();
            json!([history.index.above(id(1)).map(|index| index.id.id), earlier])
        }
        "lookup" => {
            let near = [history.index.closest(id(1)), history.index.below(id(1)), history.index.above(id(1))];
            let [closest, below, above] = near.map(|index| index.map(|index| index.id.id));
            let stored = history.message(id(1)).map(|message| message.index.timestamp);
            json!([history.exists(index(1)), stored, closest, below, above])
        }
        "top" => json!([history.top(peer), history.top_by_id(peer)].map(|index| index.map(|index| index.id.id))),
        "count" => json!(input(peer, &list(a)[3..]).count(tx.tables(), (peer, 0), index(1), index(2))),
        "fetch" => {
            let input = HistoryInput {
                ignored_timestamps: Some(int(&a[6][0])..=int(&a[6][1])),
                ignored_ids: list(&a[7]).iter().map(|id| message_id(int(id))).collect(),
                ..input(peer, &list(a)[3..])
            };
            let is_later = index(1) < index(2);
            let limit = int(&a[8]) as usize;
            let mut found = input.fetch(tx.tables(), (peer, 0), Start::at(index(1)), is_later, limit);
            found.retain(|message| if is_later { message.index <= index(2) } else { message.index >= index(2) });
            ids(found)
        }
        "album" => history.group(id(1), int(&a[2]) as usize).map_or(Value::Null, ids),
        "same" => {
            let [first, second] = [id(1), id(2)].map(|id| history.message(id).expect("message").group_stable_id);
            json!(first == second)
        }
        "store" => {
            tx.store_media(&GAP_MEDIA.object(&a[1]));
            return None;
        }
        "embedded" => {
            let media: Vec<_> = tx.tables().message(id(1)).expect("message").media;
            let found = media.iter().filter_map(|object| crate::fixtures::media(object).id);
            json!(found.map(|id| id.id).find(|id| *id == long(&a[2])))
        }
        "move" => {
            let media = (!a[2].is_null()).then(|| GAP_MEDIA.object(&a[2]));
            tx.update_media(media_id(long(&a[1])), media.as_ref()).iter().map(|index| index.id.id).collect()
        }
        "media" => {
            let row = |id| match history.media.get(media_id(id))? {
                MediaRow::Shared { references, .. } => Some(json!(["direct", id, references])),
                MediaRow::Embedded(index) => Some(json!(["reference", index.id.id, index.timestamp])),
            };
            MEDIA_IDS.filter_map(row).collect()
        }
        "resolve" => {
            let key = media_id(long(&a[1]));
            let found = [history.media.shared(key), history.media(key)];
            let [shared, found] = found.map(|found| found.and_then(|found| media(&found).id).map(|id| id.id));
            json!([history.media.exists(key), shared, found])
        }
        "search" => {
            let mut found: Vec<_> = tx.search_messages(Some(peer), text(&a[1]), None);
            found.sort_by_key(|message| message.index.id.id);
            ids(found)
        }
        "links" => {
            tx.update_peer(peer, |_| Some(PEER.object(&json!([peer.to_i64(), "owner", null, 30, false, false]))));
            for id in 30..=34 {
                let object = PEER.object(&json!([id, "peer", null, null, false, false]));
                tx.update_peer(PeerId::from_i64(id), |_| Some(object));
            }
            for (peer, id, value) in [(LINKED[0], 1, 0xac), (LINKED[1], 2, 0xbd)] {
                tx.set_story(StoryId { peer: PeerId::from_i64(peer), id }, &[value]);
            }
            return None;
        }
        "render" => {
            let message = tx.tables().message(id(1)).expect("message");
            let mut stories: Vec<_> = message.associated_stories.values().map(|story| hex(story)).collect();
            stories.sort();
            let author = message.stored.author.filter(|_| message.author.is_some());
            let peers: BTreeSet<_> = message.peers.keys().copied().chain(author).map(PeerId::to_i64).collect();
            json!([peers, stories])
        }
        name => unsupported(&format!("messagegaps {name}")),
    })
}

impl Probe {
    pub fn message_gaps(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let peer = PeerId { namespace: int(&op[1]), id: 105 };
        self.postbox.transaction(|tx| op[2..].iter().filter_map(|action| perform(action, peer, tx)).collect())
    }
}
