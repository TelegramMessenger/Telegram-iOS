use std::collections::BTreeMap;

use postbox_core::chat_list::ChatInclusion;
use postbox_core::history_input::Namespaces;
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistoryView};
use postbox_core::holes::HoleSpace;
use postbox_core::host::{AttributeInfo, MediaInfo, Object};
use postbox_core::ids::{MediaId, MessageId, MessageIndex, PeerId};
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Tables, Transaction};
use postbox_core::read_states::{PeerReadStates, ReadPosition, ReadState};
use postbox_core::stories::{PeerStoryState, StoryId, StoryItem};
use postbox_core::threads::ThreadInfo;
use postbox_core::view::{CombinedPart, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::{cached_peer_data, object, text_message, title, value, PEER_THREADS};
use crate::history::{anchor_value, ids};
use crate::unread::flag;
use crate::{bytes, hex, int, list, long, text, unsupported, Probe};

const OWNER: PeerId = PeerId { namespace: 0, id: PEER_THREADS };
const SENDER: PeerId = PeerId { namespace: 0, id: 9931 };
const MEDIA: MediaId = MediaId { namespace: 31, id: 900 };

fn id(id: i32) -> MessageId {
    MessageId { peer: OWNER, namespace: 0, id }
}

pub fn linked(ids: &Value) -> AttributeInfo {
    AttributeInfo {
        messages: list(ids).iter().map(|number| id(int(number))).collect(),
        stories: vec![StoryId { peer: SENDER, id: 8 }],
        ..AttributeInfo::default()
    }
}

fn attachment(label: &str, peer: i64) -> Object {
    object(&json!({ "attachment": [label, peer] }))
}

pub fn attached(fields: &Value) -> MediaInfo {
    MediaInfo {
        id: Some(MEDIA),
        peers: vec![PeerId::from_i64(long(&fields[1]))],
        stories: vec![StoryId { peer: SENDER, id: 7 }],
        ..MediaInfo::default()
    }
}

fn put(tx: &mut Transaction, a: &Value) {
    let options = &a[2];
    let messages = list(&a[1]).iter().map(|number| {
        let number = int(number);
        let mut message = text_message(id(number), number * 10, &format!("m{number}"));
        message.media = options["media"].as_str().map(|label| attachment(label, 9932)).into_iter().collect();
        let data = &mut message.data;
        data.attributes =
            options["refs"].as_array().map(|refs| object(&json!({ "links": refs }))).into_iter().collect();
        data.grouping_key = options["group"].as_i64();
        data.thread = options["thread"].as_i64();
        data.flags = if options["out"].as_bool() == Some(true) { 0 } else { flags::INCOMING };
        data.tags = options["tag"].as_u64().unwrap_or(0) as u32;
        data.author = Some(PeerId::from_i64(options["author"].as_i64().unwrap_or(9931)));
        message
    });
    tx.add_messages(messages.collect());
}

fn perform(tx: &mut Transaction, a: &Value) {
    match text(&a[0]) {
        "peers" => {
            for fields in &list(a)[1..] {
                let peer = PeerId::from_i64(long(&fields[0]));
                let value = json!([peer.to_i64(), fields[1], null, null, false, null, peer == OWNER]);
                tx.update_peer(peer, |_| Some(object(&value)));
            }
        }
        "put" => put(tx, a),
        "remove" => {
            let ids: Vec<_> = list(&a[1]).iter().map(|number| id(int(number))).collect();
            tx.delete_messages(&ids, |_| {});
        }
        "media" => {
            let replacement = a[1].as_str().map(|label| attachment(label, long(&a[2])));
            tx.update_media(MEDIA, replacement.as_ref());
        }
        "cache" => {
            let links: Vec<_> = list(&a[1]).iter().map(|number| json!([OWNER.to_i64(), number])).collect();
            tx.update_cached_peer_data(OWNER, |_| Some(object(&json!([[], null, links]))));
        }
        "chat" => tx.set_chat_state(OWNER, &object(&a[1])),
        "story" => tx.set_story(StoryId { peer: SENDER, id: int(&a[1]) }, &bytes(&a[2])),
        "items" => {
            let items = list(&a[1]).iter().map(|number| StoryItem {
                id: int(number),
                value: vec![1],
                expiration: None,
                is_close_friends: int(number) == 8,
                is_live_stream: false,
            });
            tx.replace_story_items(SENDER, &items.collect::<Vec<_>>());
        }
        "seen" => tx.set_peer_story_state(SENDER, Some(&PeerStoryState { entry: vec![1], max_seen_id: int(&a[1]) })),
        "topic" => {
            let info = a[2].as_i64().map(|_| ThreadInfo { max_outgoing_read: int(&a[2]), ..ThreadInfo::default() });
            tx.set_thread_info(OWNER, long(&a[1]), info);
        }
        "include" => tx.set_chat_inclusion(OWNER, ChatInclusion::Included { group: 0, pin: None, minimum: None }),
        "read" => {
            let (read, count) = (int(&a[1]), int(&a[2]));
            let state = match a[3].as_i64() {
                Some(_) => {
                    let index = MessageIndex { id: id(read), timestamp: int(&a[3]) };
                    let position = ReadPosition::Indices { incoming: index, outgoing: index };
                    ReadState { position, count, is_marked_unread: false }
                }
                None => ReadState::ids(read, 0, 100, count, false),
            };
            tx.reset_read_states(&BTreeMap::from([(OWNER, PeerReadStates::from([(0, state)]))]));
        }
        name => unsupported(&format!("replay {name}")),
    }
}

fn metadata(part: &CombinedPart) -> Vec<Value> {
    match part {
        CombinedPart::CachedPeerData(view) => {
            let mut texts: Vec<_> = view.messages().values().map(|message| &message.stored.text).collect();
            texts.sort_unstable();
            let ids = |data: &Object| cached_peer_data(data).messages.iter().map(|id| id.id).collect::<Vec<_>>();
            vec![json!(view.data().map(ids)), json!(texts)]
        }
        CombinedPart::ChatState(view) => vec![json!(view.state().map(value))],
        CombinedPart::MessageGroup(view) => {
            vec![view.messages().iter().map(|message| message.stored.text.clone()).collect()]
        }
        _ => unreachable!("only requested parts"),
    }
}

fn snapshot(view: &HistoryView, mode: &str) -> Value {
    let snapshot = view.snapshot();
    let messages = snapshot.entries.iter().map(|entry| (&entry.entry.message, entry.is_read));
    match mode {
        "forum" => messages.map(|(message, is_read)| json!([message.id().id, is_read])).collect(),
        "metadata" => view.companions().iter().flat_map(metadata).collect(),
        "stories" => {
            let stats = view.story_stats().get(&SENDER);
            let stats = stats.map(|stats| json!([stats.total, stats.unseen, stats.has_unseen_close_friends]));
            let stories = messages.map(|(message, _)| {
                message.associated_stories.iter().map(|(id, value)| json!([id.id, hex(value)])).collect::<Vec<_>>()
            });
            json!([stats, stories.collect::<Vec<_>>()])
        }
        "media" => {
            let label = |media: &Object| value(media)["attachment"][0].clone();
            let rows = messages.map(|(message, _)| {
                let labels: Vec<_> = message.media.iter().map(label).collect();
                let peers = [9932, 9933].into_iter().filter_map(|peer| message.peers.get(&PeerId::from_i64(peer)));
                json!([message.id().id, labels, peers.map(|peer| title(Some(peer))).collect::<Vec<_>>()])
            });
            rows.collect()
        }
        "replies" => {
            let rows = messages.map(|(message, _)| {
                let author =
                    |id| title(message.associated_messages.get(id).and_then(|message| message.author.as_ref()));
                let references: Vec<_> = message.associated_ids.iter().map(author).collect();
                json!([message.id().id, title(message.author.as_ref()), references])
            });
            rows.collect()
        }
        _ => {
            let anchor = anchor_value(snapshot.anchor, |index| json!([index.id.id, index.timestamp]));
            json!([anchor, ids(&snapshot), view.is_in_chat_list()])
        }
    }
}

impl Probe {
    pub fn replay(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let mode = text(&op[1]).to_owned();
        if mode == "offsets" {
            unsupported("replay offsets");
        }
        let options = &op[2];
        for batch in list(&op[3]) {
            self.postbox.transaction(|tx| list(batch).iter().for_each(|a| perform(tx, a)))?;
        }
        let anchor = match options["at"].as_i64() {
            _ if mode == "unread" => HistoryAnchor::Unread,
            Some(_) => {
                HistoryAnchor::Index(MessageIndex { id: id(int(&options["at"])), timestamp: int(&options["at"]) * 10 })
            }
            None => HistoryAnchor::Latest,
        };
        let companions = match mode.as_str() {
            "metadata" => {
                vec![ViewKey::CachedPeerData((OWNER, true)), ViewKey::ChatState(OWNER), ViewKey::MessageGroup(id(2))]
            }
            _ => Vec::new(),
        };
        let skipped = &options["skip"];
        let view = |tables: &Tables| {
            let location = tables.chat_location(OWNER, options["thread"].as_i64());
            let request = HistoryRequest {
                space: options["tag"].as_u64().map_or(HoleSpace::Everywhere, |tag| HoleSpace::Tag(tag as u32)),
                namespaces: Namespaces::Only([0].into()),
                completes_groups: options.get("expand").is_some_and(flag),
                ignored_timestamps: skipped.as_array().map(|_| int(&skipped[0])..=int(&skipped[1])),
                companions,
                ..HistoryRequest::new(location, anchor, options["count"].as_u64().unwrap_or(20) as usize)
            };
            HistoryView::new(tables, request)
        };
        let mode = mode.clone();
        self.observe(view, move |view| snapshot(view, &mode), &op[4..], perform)
    }
}
